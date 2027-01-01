// ==JiruHubExtension==
// @name         MangaDex
// @version       v0.0.11
// @discoverFilters true
// @author       サメeri
// @lang         all
// @license      MIT
// @icon          https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/mangadex.org.png
// @package       mangadex.org
// @type         manga
// @webSite      https://api.mangadex.org
// ==/JiruHubExtension==
// Autoría original: bethro

function localized(values, language) {
  if (!values) return "";
  return [values[language], values.en, ...Object.values(values)]
    .find(value => typeof value === "string" && value.trim()) || "";
}

function mangaCard(manga, language, thumbnail = true, statistics) {
  const cover = manga.relationships.find(item => item.type === "cover_art");
  const file = cover?.attributes?.fileName;
  return {
    title: localized(manga.attributes.title, language) || "Sin título",
    url: manga.id,
    anilistId: Number(manga.attributes.links?.al) || null,
    tags: (manga.attributes.tags || []).map(tag => localized(tag.attributes?.name, language)).filter(Boolean),
    releaseDate: manga.attributes.year || null,
    popularity: statistics?.[manga.id]?.follows ?? null,
    cover: file ? `https://uploads.mangadex.org/covers/${manga.id}/${file}${thumbnail ? ".256.jpg" : ""}` : null
  };
}

export default class extends Extension {
  async req(url, timeoutMs) {
    return this.request(url.replaceAll("[","%5B").replaceAll("]","%5D"), {
      timeoutMs,
      headers: {
        "Miru-Url": await this.getSetting("mangadex"),
        // MangaDex API requires the app's identifying User-Agent.
        "User-Agent": "JiruHub/0.1.3 (Linux; x86_64)",
        "Accept": "application/json",
      },
    });
  }

  async load() {
    this.registerSetting({
      title: "MangaDex API",
      key: "mangadex",
      type: "input",
      description: "MangaDex API URL",
      defaultValue: "https://api.mangadex.org",
    });

    this.registerSetting({
      title: "Idioma preferido",
      key: "lang",
      type: "input",
      description: "Código de idioma para capítulos y sinopsis, por ejemplo es-la, es, en o pt-br",
      defaultValue: "es-la",
    })

    this.registerSetting({
      title: "Invertir capítulos",
      key: "reverseChaptersOrder",
      type: "toggle",
      description: "Mostrar primero los capítulos recientes",
      defaultValue: "false",
    });
  }

  async cards(rows) {
    const language = await this.getSetting("lang");
    if (!rows.length) return [];
    let statistics;
    try {
      const ids = rows.map(row => "manga[]=" + encodeURIComponent(row.id)).join("&");
      statistics = (await this.req("/statistics/manga?" + ids, 2000)).statistics;
    } catch (_) {
      // Browsing still works if follower counts are unavailable.
    }
    return rows.map(row => mangaCard(row, language, true, statistics));
  }

  async latest(page) {
    const offset = page > 1 ? (page - 1) * 30 : 0;
    const res = await this.req(
      `/manga?order[rating]=desc&limit=30&offset=${offset}&includes[]=cover_art`
    );

    return this.cards(res.data);
  }

  async createFilter() {
    const language = await this.getSetting("lang");
    const options = {any: "Any"};
    // Genre/tag IDs come from MangaDex, never guessed from translated text.
    const response = await this.req("/manga/tag", 4000);
    for (const row of response.data || []) {
      const label = localized(row.attributes?.name, language);
      if (typeof row.id === "string" && /^[0-9a-f-]{36}$/i.test(row.id) && label) {
        options[row.id] = label;
      }
    }
    const years = {any: "Any"};
    for (let year = new Date().getFullYear() + 1; year >= 1900; year--) {
      years[String(year)] = String(year);
    }
    return {
      genre: {title: "Genre / tag", min: 0, max: 1, default: "any", options},
      year: {title: "Year", min: 0, max: 1, default: "any", options: years}
    };
  }

  async search(keyword, page, filter) {
    const limit = 30;
    const offset = (Math.max(1, Number(page) || 1) - 1) * limit;
    const query = String(keyword || "").trim();
    const params = [`limit=${limit}`, `offset=${offset}`, "includes[]=cover_art"];
    if (query) params.push("title=" + encodeURIComponent(query));
    else params.push("order[rating]=desc");
    const genre = filter?.genre?.[0];
    const year = filter?.year?.[0];
    if (genre && genre !== "any") {
      if (!/^[0-9a-f-]{36}$/i.test(genre)) throw Error("Invalid tag ID");
      params.push("includedTags[]=" + encodeURIComponent(genre));
    }
    if (year && year !== "any") {
      if (!/^\d{4}$/.test(year) || Number(year) < 1900 || Number(year) > 2100) throw Error("Invalid year");
      params.push("year=" + encodeURIComponent(year));
    }
    const response = await this.req("/manga?" + params.join("&"));
    return this.cards(response.data);
  }

  async detail(mangaId, readerLanguage) {
    const { data: manga } = await this.req('/manga/' + encodeURIComponent(mangaId) + '?includes[]=cover_art');
    const a = manga.attributes;
    const preference = String(readerLanguage || await this.getSetting('lang') || 'es-la').toLowerCase();
    const languages = [...new Set((a.availableTranslatedLanguages || [])
      .filter(code => typeof code === 'string' && /^[a-z]{2,3}(-[a-z]{2,4})?$/.test(code)))].sort();
    const first = [preference, 'es-la', 'es', 'en'].find(code => languages.includes(code)) || languages[0];
    const episodes = languages.map(title => ({title, edition: 'reader-language', urls: []}));
    if (first) {
      const preferred = episodes.find(group => group.title === first);
      // Always show the other editions, even if the chosen feed is offline.
      try {
        preferred.urls = await this.readerChapters(mangaId, first);
      } catch (_) {
        // The reader can retry a pending group without reloading the book.
      }
    }
    return {
      ...mangaCard(manga, preference, false),
      desc: localized(a.description, preference),
      format: ({ja:'Manga', ko:'Manhwa', zh:'Manhua', 'zh-hk':'Manhua'})[a.originalLanguage] || 'Cómic',
      status: a.status, episodes,
    };
  }

  async readerChapters(id, lang) {
    const chapters = [];
    const seen = new Set();
    for (let offset = 0; offset < 10000;) {
      const page = await this.req('/manga/' + encodeURIComponent(id) +
        '/feed?order[volume]=asc&order[chapter]=asc&limit=500&offset=' + offset +
        '&translatedLanguage%5B%5D=' + encodeURIComponent(lang));
      if (!page.data.length) break;
      const before = seen.size;
      for (const item of page.data) {
        const a = item.attributes;
        if (a.translatedLanguage !== lang || seen.has(item.id)) continue;
        seen.add(item.id);
        if (a.externalUrl) continue;
        const number = String(a.chapter || '').trim();
        chapters.push({
          name: number ? 'Capítulo ' + number : (a.title || 'Especial'),
          title: a.title || null, url: item.id,
          episodeNumber: /^[1-9][0-9]*$/.test(number) ? Number(number) : null,
        });
      }
      offset += page.data.length;
      if (offset >= page.total || seen.size === before || !page.total) break;
    }
    if (await this.getSetting('reverseChaptersOrder') === 'true') chapters.reverse();
    return chapters;
  }

  async watch(chapterId) {
    const response = await this.req(`/at-home/server/${chapterId}`);
    let { baseUrl: host, chapter: { hash: chapterHash, data } } = response;

    const urls = data.map(filename => `${host}/data/${chapterHash}/${filename}`);

    return { urls };
  }
}

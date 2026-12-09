// ==JiruHubExtension==
// @name         MangaDex
// @version      v0.0.5
// @author       bethro
// @lang         all
// @license      MIT
// @icon         https://mangadex.org/img/avatar.png
// @package      mangadex.org
// @type         manga
// @webSite      https://api.mangadex.org
// ==/JiruHubExtension==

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
    tags: (manga.attributes.tags || []).map(tag => localized(tag.attributes?.name, language)).filter(Boolean),
    releaseDate: manga.attributes.year || null,
    popularity: statistics?.[manga.id]?.follows ?? null,
    cover: file ? `https://uploads.mangadex.org/covers/${manga.id}/${file}${thumbnail ? ".256.jpg" : ""}` : null
  };
}

export default class extends Extension {
  async req(url, timeoutMs) {
    return this.request(url, {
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
      title: "Preferred Language",
      key: "lang",
      type: "input",
      description: "Chapters will be downloaded in this language",
      defaultValue: "en",
    })

    this.registerSetting({
      title: "Reverse Order of Chapters",
      key: "reverseChaptersOrder",
      type: "toggle",
      description: "Reverse the order of chapters",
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

  async search(keyword, page) {
    const limit = 30;
    const offset = (page - 1) * limit;

    const response = await this.req(
      `/manga?title=${encodeURIComponent(keyword)}&limit=${limit}&offset=${offset}&includes[]=cover_art`
    );
    return this.cards(response.data);
  }

async detail(mangaId) {
  const mangaRes = await this.req(`/manga/${mangaId}?includes[]=cover_art`);
  const manga = mangaRes.data;
  const preferredLang = await this.getSetting("lang"); 

  const metadata = manga.attributes.tags
    .filter((tag) => tag.group === "genre")
    .reduce((metadata, tag) => {
      metadata[tag.name] = tag.description;
      return metadata;
    }, {});

  const chapRes = await this.req(`/manga/${mangaId}/feed?&order[volume]=asc&order[chapter]=asc&limit=500&translatedLanguage%5B%5D=${preferredLang}`);
  const chapters = chapRes.data;

  if (await this.getSetting("reverseChaptersOrder") === "true") {
    chapters.reverse();
  }

  const chapMap = new Map();

  for (const item of chapters) {
    const lang = item.attributes.translatedLanguage;
    const chapter = {
      name: `Chapter ${item.attributes.chapter}`,
      url: item.id,
    };

    if (!chapMap.has(lang)) {
      chapMap.set(lang, [chapter]);
    } else {
      chapMap.get(lang).push(chapter);
    }
  }

  const sortedChapMap = new Map([...chapMap.entries()].sort((a, b) => {
    if (a[0] === preferredLang) return -1;
    if (b[0] === preferredLang) return 1;
    return a[0].localeCompare(b[0]); // order alphabetically
  }));

  const episodes = Array.from(sortedChapMap.entries()).map(([lang, list]) => ({
    title: lang,
    urls: list,
  }));

  return {
    ...mangaCard(manga, preferredLang, false),
    desc: localized(manga.attributes.description, preferredLang),
    metadata,
    episodes,
  };
}

  async watch(chapterId) {
    const response = await this.req(`/at-home/server/${chapterId}`);
    let { baseUrl: host, chapter: { hash: chapterHash, data } } = response;

    const urls = data.map(filename => `${host}/data/${chapterHash}/${filename}`);

    return { urls };
  }
}

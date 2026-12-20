// ==JiruHubExtension==
// @name         AnimeX
// @package       animex.one
// @version       v0.1.4
// @author       サメeri
// @lang         en
// @type         bangumi
// @license      MIT
// @webSite      https://animex.one
// @icon          https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/animex.one.png
// ==/JiruHubExtension==

const base = "https://animex.one";
const catalogHost = "https://graphql.animex.one";
const episodeHost = "https://pp.animex.one";
const catalogQuery = `query Catalog($filter: AnimeCatalogFilterInput, $sort: [AnimeSortInput!], $limit: Int, $offset: Int) {
  catalogAnime(filter: $filter, sort: $sort, limit: $limit, offset: $offset) {
    items { anilistId titleEnglish titleRomaji coverImage isAdult }
  }
}`;

function title(item) {
  return item.titleEnglish || item.titleRomaji;
}

function cover(item) {
  return item.coverImage?.extraLarge || item.coverImage?.large || "";
}

function slug(item) {
  return title(item).toLowerCase().trim().replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "") +
    "-" + item.anilistId;
}

function cards(items) {
  const results = new Map();
  for (const item of items) {
    if (!item.isAdult && item.anilistId && title(item)) {
      results.set(item.anilistId, { anilistId: item.anilistId, title: title(item), cover: cover(item), url: base + "/anime/" + slug(item) });
    }
  }
  return [...results.values()];
}

export default class extends Extension {
  get(url, referer = base + "/home") {
    return this.request("", {
      timeoutMs: 8000,
      headers: { "Miru-Url": url, Referer: referer, Origin: base },
    });
  }

  async latest(page) {
    const number = Math.max(1, Number(page) || 1);
    const result = await this.get(catalogHost + "/api/recent?page=" + number);
    return cards(result.results);
  }

  async catalog(page, query, field) {
    const limit = 24;
    const number = Math.max(1, Number(page) || 1);
    const { data } = await this.request("", {
      method: "POST",
      timeoutMs: 8000,
      headers: {
        "Miru-Url": catalogHost + "/graphql", "Content-Type": "application/json",
        Origin: base, Referer: base + "/catalog",
      },
      data: JSON.stringify({
        query: catalogQuery,
        variables: {
          filter: query ? { query, includeAdult: false } : { includeAdult: false },
          sort: [{ field, direction: "DESC" }], limit, offset: (number - 1) * limit,
        },
      }),
    });
    if (!data?.catalogAnime) throw new Error("AnimeX no devolvió el catálogo.");
    return cards(data.catalogAnime.items);
  }

  popular(page) {
    return this.catalog(page, "", "POPULARITY");
  }

  trending(page) {
    return this.catalog(page, "", "TRENDING");
  }

  search(query, page) {
    return query.trim() ? this.catalog(page, query.trim(), "POPULARITY") : this.latest(page);
  }

  async detail(url) {
    const route = /^(?:https:\/\/animex\.one)?(\/anime\/([a-z0-9-]+-\d+))\/?(?:[?#].*)?$/i.exec(url);
    if (!route) throw new Error("Enlace de AnimeX no válido.");
    const page = base + route[1], watch = base + "/watch/" + route[2] + "-episode-";
    const rows = new Map();
    let name, image, desc;
    const evidence = {anilistId: Number(route[2].split("-").pop())};
    function add(value, label, thumbnail) {
      if (!/^\d+(?:\.\d+)?$/.test(String(value))) return;
      const number = Number(value);
      if (!Number.isFinite(number) || rows.has(number)) return;
      const row = {name: "Episodio " + value + (label ? " · " + label : ""), url: watch + value};
      if (Number.isInteger(number) && number > 0) row.episodeNumber = number;
      else row.episodeOrdinal = String(value);
      if (typeof thumbnail === "string" && /^https:\/\//.test(thumbnail)) row.thumbnail = thumbnail;
      rows.set(number, row);
    }
    try {
      const response = await this.get(page + "/__data.json", page);
      const table = response?.nodes?.find(node => node?.data?.[0]?.animeInfo != null)?.data;
      const info = table && table[table[0].animeInfo];
      if (!info) throw new Error("AnimeX no devolvió la ficha del anime.");
      name = table[info.titleEnglish] || table[info.titleRomaji] || table[info.title];
      evidence.altTitles = [table[info.titleRomaji], table[info.titleEnglish], table[info.titleNative]]
        .filter(t => typeof t === "string" && t !== name);
      evidence.status = table[info.status];
      evidence.format = table[info.format];
      evidence.year = table[info.seasonYear];
      evidence.malId = table[info.idMal];
      if (Number.isSafeInteger(table[info.episodes])) evidence.episodeCount = table[info.episodes];
      const images = table[info.coverImage] || {};
      image = table[images.extraLarge] || table[images.large] || "";
      desc = String(table[info.description] || "").replace(/<[^>]+>/g, " ").trim();
      if (!name) throw new Error("Falta el título de AnimeX.");
      if (table[info.status] !== "NOT_YET_RELEASED") {
        const id = table[info.slug];
        if (!id) throw new Error("Falta el identificador de AnimeX.");
        const data = await this.get(episodeHost + "/rest/api/episodes?id=" + encodeURIComponent(id), page);
        const episodes = Array.isArray(data) ? data : data?.episodes ?? data?.results;
        if (!Array.isArray(episodes)) throw new Error("AnimeX no devolvió los episodios.");
        const audio = new Map();
        const available = flag => flag === true || flag === 1 || flag === "1";
        for (const episode of episodes) {
          const sub = available(episode?.hasSub), dub = available(episode?.hasDub);
          if (!sub && !dub) continue;
          add(episode.number, episode.titles?.en, episode.img);
          const n = Number(episode.number);
          const flags = audio.get(n) || {};
          audio.set(n, { sub: flags.sub || sub, dub: flags.dub || dub });
        }
        for (const [n, row] of rows) {
          const {sub, dub} = audio.get(n);
          row.name += " · " + (sub && dub ? "SUB / DUB" : sub ? "SUB" : "DUB");
        }
        if (!rows.size) throw new Error("No hay episodios disponibles en AnimeX.");
      }
    } catch (error) {
      // Server-rendered episode links are independent of the indexed JSON
      // table and of the secondary episode API. Never infer a list from totals.
      let html;
      try { html = await this.get(page); } catch (_) { throw error; }
      if (typeof html !== "string") throw error;
      const heading = html.match(/<h1\b[^>]*>([\s\S]*?)<\/h1>/i)?.[1];
      name ||= heading?.replace(/<[^>]+>/g, "").trim();
      for (const [, path, number] of html.matchAll(/<a\b[^>]*\shref=["'](?:https:\/\/animex\.one)?\/watch\/([a-z0-9-]+)-episode-(\d+(?:\.\d+)?)\/?["']/gi)) {
        if (path === route[2]) add(number);
      }
      if (!name || !rows.size) throw error;
    }
    const urls = [...rows].sort((a,b) => a[0] - b[0]).map(entry => entry[1]);
    return {
      title: name, cover: image || "", desc: desc || "", ...evidence,
      episodes: urls.length ? [{title: "Episodios", urls}] : [],
    };
  }

  async watch(url) {
    if (!/^https:\/\/animex\.one\/watch\/[a-z0-9-]+-episode-\d+(?:\.\d+)?\/?$/i.test(url)) {
      throw new Error("Enlace de episodio de AnimeX no válido.");
    }
    return { type: "browser", url, headers: {} };
  }
}

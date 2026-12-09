// ==JiruHubExtension==
// @name         AnimeX
// @package      animex.one
// @version      v0.1.0
// @author       サメeri
// @lang         en
// @type         bangumi
// @license      MIT
// @webSite      https://animex.one
// @icon         https://animex.one/icons/ios/180.png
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
      results.set(item.anilistId, { title: title(item), cover: cover(item), url: base + "/anime/" + slug(item) });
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
    const response = await this.get(url.replace(/\/$/, "") + "/__data.json", url);
    const table = response.nodes?.find(node => node?.data?.[0]?.animeInfo != null)?.data;
    if (!table) throw new Error("AnimeX no devolvió la ficha del anime.");

    const info = table[table[0].animeInfo];
    const item = {
      anilistId: table[info.anilistId],
      titleEnglish: table[info.titleEnglish],
      titleRomaji: table[info.titleRomaji],
    };
    const images = table[info.coverImage] || {};
    const desc = String(table[info.description] || "").replace(/<[^>]+>/g, " ").trim();
    const urls = [];
    if (table[info.status] !== "NOT_YET_RELEASED") {
      const episodes = await this.get(episodeHost + "/rest/api/episodes?id=" +
        encodeURIComponent(table[info.slug]), url);
      for (const episode of episodes) {
        if (!episode.hasSub && !episode.hasDub) continue;
        const number = episode.number;
        urls.push({
          name: "Episodio " + number + (episode.titles?.en ? " · " + episode.titles.en : ""),
          url: base + "/watch/" + slug(item) + "-episode-" + number,
        });
      }
    }
    return {
      title: title(item), cover: table[images.extraLarge] || table[images.large] || "", desc,
      episodes: urls.length ? [{ title: "Episodios", urls }] : [],
    };
  }

  async watch(url) {
    return { type: "browser", url };
  }
}

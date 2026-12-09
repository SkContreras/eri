// ==JiruHubExtension==
// @name         AnimeAV1
// @package      animeav1.com
// @version      v0.1.0
// @author       サメeri
// @lang         es
// @type         bangumi
// @license      MIT
// @webSite      https://animeav1.com
// @icon         https://animeav1.com/favicon.png
// ==/JiruHubExtension==

const base = "https://animeav1.com";

function unpack(table, index = 0) {
  if (index < 0) return null;
  const value = table[index];
  if (Array.isArray(value)) return value.map(item => unpack(table, item));
  if (value && typeof value === "object") {
    return Object.fromEntries(Object.entries(value).map(([key, item]) => [key, unpack(table, item)]));
  }
  return value;
}

function cover(id) {
  return "https://cdn.animeav1.com/covers/" + id + ".jpg";
}

export default class extends Extension {
  get(url, referer = base + "/") {
    return this.request("", { timeoutMs: 6500, headers: { "Miru-Url": url, Referer: referer } });
  }

  async data(path, query = "") {
    const response = await this.get(path.replace(/\/$/, "") + "/__data.json" + query, path);
    const node = response.nodes?.[response.nodes.length - 1];
    if (node?.type !== "data" || !Array.isArray(node.data)) {
      throw new Error("AnimeAV1 no devolvió los datos solicitados.");
    }
    return unpack(node.data);
  }

  async catalog(page, query = "") {
    const number = Math.max(1, Number(page) || 1);
    const data = await this.data(base + "/catalogo", "?page=" + number + query);
    if (number > data.pagination.totalPages || number !== data.pagination.currentPage) return [];
    return data.results.map(item => ({
      title: item.title, url: base + "/media/" + item.slug, cover: cover(item.id),
      subIndicator: item.category?.name || "",
    }));
  }

  latest(page) {
    return this.catalog(page);
  }

  search(query, page) {
    return this.catalog(page, "&search=" + encodeURIComponent(query.trim()));
  }

  async detail(url) {
    const { media } = await this.data(url);
    const urls = media.episodes.map(episode => ({
      name: "Episodio " + episode.number,
      url: base + "/media/" + media.slug + "/" + episode.number,
    }));
    return {
      title: media.title, cover: cover(media.id), desc: media.synopsis || "",
      episodes: urls.length ? [{ title: "Episodios", urls }] : [],
    };
  }

  async watch(url) {
    const { embeds } = await this.data(url);
    for (const server of Object.values(embeds || {}).flat()) {
      const embed = server.url;
      if (!embed?.startsWith("https://")) continue;
      const direct = embed.match(/\.(m3u8|mp4)(?:[?#]|$)/i)?.[1]?.toLowerCase();
      if (direct) return { type: direct === "m3u8" ? "hls" : "mp4", url: embed, headers: { Referer: url } };
      try {
        const html = await this.get(embed, url);
        const stream = html.match(/(?:\bsrc\s*=|\b(?:file|src|url)\s*:)\s*["'](https:\/\/[^"'\s]+?\.(m3u8|mp4)(?:\?[^"'\s]*)?)["']/i);
        if (stream) return {
          type: stream[2].toLowerCase() === "m3u8" ? "hls" : "mp4",
          url: stream[1].replace(/&amp;/g, "&"), headers: { Referer: embed },
        };
      } catch (_) {
        // Probar el siguiente servidor publicado por AnimeAV1.
      }
    }
    return { type: "browser", url };
  }
}

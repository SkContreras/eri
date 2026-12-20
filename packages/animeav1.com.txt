// ==JiruHubExtension==
// @name         AnimeAV1
// @package       animeav1.com
// @version       v0.1.4
// @author       サメeri
// @lang         es
// @type         bangumi
// @license      MIT
// @webSite      https://animeav1.com
// @icon          https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/animeav1.com.png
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

function positiveNumber(value) {
  if (typeof value !== "number" && typeof value !== "string") return undefined;
  return /^[1-9]\d*$/.test(String(value)) && Number.isSafeInteger(Number(value))
    ? Number(value) : undefined;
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
      releaseDate: item.startDate,
      episodeCount: positiveNumber(item.episodesCount),
      tags: Array.isArray(item.genres) ? item.genres.map(genre => genre?.name).filter(Boolean) : [],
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
      ...(/^[1-9]\d*$/.test(String(episode.number)) && Number.isSafeInteger(Number(episode.number))
        ? { episodeNumber: Number(episode.number) } : {}),
      url: base + "/media/" + media.slug + "/" + episode.number,
    }));
    return {
      title: media.title, cover: cover(media.id), desc: media.synopsis || "",
      // Catalogue ids and episode ids are local to the source. Only the
      // explicit MyAnimeList field can identify this release to AniSkip.
      malId: positiveNumber(media.malId),
      episodeCount: positiveNumber(media.episodesCount),
      releaseDate: media.startDate,
      format: media.category?.malId,
      altTitles: media.aka && typeof media.aka === "object"
        ? Object.values(media.aka).filter(name => typeof name === "string" && name.trim()) : [],
      episodes: urls.length ? [{ title: "Episodios", urls }] : [],
    };
  }

  async resolve(embed, referer) {
    const direct = embed.match(/\.(m3u8|mp4)(?:[?#]|$)/i)?.[1]?.toLowerCase();
    if (direct) {
      return { type: direct === "m3u8" ? "hls" : "mp4", url: embed, headers: { Referer: referer } };
    }
    const html = await this.get(embed, referer);
    const media = typeof html === "string" && html.match(
      /(?:\bsrc\s*=|\b(?:file|src|url)\s*:)\s*["'](https:\/\/[^"'\s]+?\.(m3u8|mp4)(?:\?[^"'\s]*)?)["']/i
    );
    if (!media) return null;
    return {
      type: media[2].toLowerCase() === "m3u8" ? "hls" : "mp4",
      url: media[1].replace(/&amp;/g, "&"), headers: { Referer: embed },
    };
  }

  async watch(url) {
    if (!url.startsWith(base + "/media/")) {
      if (!url.startsWith("https://")) throw new Error("Servidor no válido.");
      return await this.resolve(url, base + "/") || { type: "browser", url };
    }

    const { embeds } = await this.data(url);
    const servers = new Map();
    for (const [language, options] of Object.entries(embeds || {})) {
      if (!Array.isArray(options) || !language.trim() || language.includes(" · ")) continue;
      for (const server of options) {
        if (servers.size >= 40) break;
        if (typeof server?.url === "string" && /^https:\/\/[^\s\\]+$/.test(server.url) &&
            typeof server.server === "string" && server.server.trim()) {
          const label = language.trim() + " · " + server.server.trim();
          if (label.length > 64 || /[\x00-\x1f]/.test(label)) continue;
          let name = label, number = 1;
          while (servers.has(name) && servers.get(name) !== server.url) name = label + " " + (++number);
          servers.set(name, server.url);
        }
      }
    }
    // Keep download retries and older clients in the selected audio group.
    // New players can explicitly switch to any of the advertised groups.
    const serverChoices = Object.fromEntries(servers);
    const list = name => ({
      "X-Servers": JSON.stringify(Object.fromEntries(
        [...servers].filter(([key]) => key.split(" · ")[0] === name.split(" · ")[0]),
      )),
    });
    for (const [name, embed] of servers) {
      try {
        const stream = await this.resolve(embed, url);
        if (stream) {
          return { ...stream, serverChoices, headers: { ...stream.headers, ...list(name), "X-Primary-Server": name } };
        }
      } catch (_) {
        // Probar el siguiente servidor anunciado por AnimeAV1.
      }
    }
    return servers.size
      ? { type: "hls", url: "error://no-playable-server", serverChoices, headers: list(servers.keys().next().value) }
      : { type: "browser", url };
  }
}

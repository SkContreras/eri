// ==JiruHubExtension==
// @name         AnimeYT
// @package      animeyt.cc
// @version      v0.2.0
// @author       ERI
// @lang         es
// @type         bangumi
// @license      MIT
// @webSite      https://animeyt.cc
// ==/JiruHubExtension==

const base = "https://animeyt.cc";
const entities = { amp: "&", quot: '"', apos: "'", lt: "<", gt: ">", nbsp: " " };

function plain(text = "") {
  return text.replace(/<[^>]*>/g, " ").replace(/&(#x[\da-f]+|#\d+|\w+);/gi, (entity, key) => {
    if (!key.startsWith("#")) return entities[key] ?? entity;
    const number = /^#x/i.test(key) ? parseInt(key.slice(2), 16) : Number(key.slice(1));
    return number <= 0x10ffff ? String.fromCodePoint(number) : entity;
  }).replace(/\s+/g, " ").trim();
}

function attr(tag = "", name) {
  return plain(tag.match(new RegExp('\\s' + name + '="([^"]*)"'))?.[1]);
}

function siteUrl(value) {
  const url = value.startsWith("/") && !value.startsWith("//") ? base + value : value;
  return url.startsWith(base + "/") ? url : "";
}

function cards(html) {
  const results = new Map();
  for (const [card] of html.matchAll(/<article\b[^>]*class="aniyt-anime-card"[^>]*>[\s\S]*?<\/article>/gi)) {
    const image = card.match(/<img\b[^>]*>/i)?.[0];
    const link = card.match(/<h3\b[^>]*>\s*(<a\b[^>]*>)([\s\S]*?)<\/a>/i);
    if (!link) continue;
    const url = siteUrl(attr(link[1], "href"));
    const title = plain(link[2]);
    const cover = attr(image, "data-src") || attr(image, "src");
    if (url && title) results.set(url, { title, url, cover: /^https:\/\//.test(cover) ? cover : "" });
  }
  return [...results.values()];
}

function addEpisodes(html, episodes) {
  for (const [card] of html.matchAll(/<article\b[^>]*class="aniyt-episode-card"[^>]*>[\s\S]*?<\/article>/gi)) {
    const link = card.match(/<a\b[^>]*class="aniyt-episode-media"[^>]*>/i)?.[0];
    const url = siteUrl(attr(link, "href"));
    const label = plain(card.match(/class="aniyt-card-code"[^>]*>([^<]*)/i)?.[1]);
    const number = label.match(/\bEP\s+(\d+(?:[.,]\d+)?)/i)?.[1];
    if (url && label && !episodes.has(url)) {
      episodes.set(url, { name: number ? "Episodio " + number : label, url });
    }
  }
}

export default class extends Extension {
  get(url, referer = base + "/") {
    return this.request("", {
      timeoutMs: 8000,
      headers: { "Miru-Url": url, Referer: referer },
    });
  }

  async latest(page) {
    const number = Math.max(1, Number(page) || 1);
    if (this.lastPage && number > this.lastPage) return [];
    const html = await this.get(base + "/tv/" + (number > 1 ? "page/" + number + "/" : ""));
    if (!/aniyt-section--catalog/.test(html)) throw new Error("AnimeYT no devolvió el catálogo.");
    if (!/class="next page-numbers"/.test(html)) this.lastPage = number;
    return cards(html);
  }

  async search(query, page) {
    const term = query.trim();
    if (!term) return this.latest(page);
    const number = Math.max(1, Number(page) || 1);
    if (this.lastSearch?.term === term && number > this.lastSearch.page) return [];
    const path = number > 1 ? "/page/" + number + "/" : "/";
    const html = await this.get(base + path + "?s=" + encodeURIComponent(term));
    if (!/class="next page-numbers"/.test(html)) this.lastSearch = { term, page: number };
    return cards(html);
  }

  async detail(url) {
    const html = await this.get(url);
    const title = plain(html.match(/<h1\b[^>]*>([\s\S]*?)<\/h1>/i)?.[1]);
    if (!title) throw new Error("AnimeYT no devolvió la ficha.");
    const cover = attr(html.match(/<meta\b[^>]*property="og:image"[^>]*>/i)?.[0], "content");
    const desc = attr(html.match(/<meta\b[^>]*property="og:description"[^>]*>/i)?.[0], "content");
    const episodes = new Map();
    addEpisodes(html, episodes);

    const controls = html.match(/<section\b[^>]*\bdata-abismo-episode-browser\b[^>]*>/i)?.[0];
    const blocks = Number(attr(controls, "data-blocks"));
    const id = attr(controls, "data-anime-id");
    const endpoint = siteUrl(attr(controls, "data-endpoint"));
    if (blocks > 1 && /^\d+$/.test(id) && endpoint) {
      const select = html.match(/<select\b[^>]*name="ep_bloque"[^>]*>([\s\S]*?)<\/select>/i)?.[1] || "";
      const pages = [...select.matchAll(/<option\s+value="(\d+)"([^>]*)>/g)]
        .filter(match => !/\bselected\b/.test(match[2]))
        .map(match => match[1]);
      for (let first = 0; first < pages.length; first += 5) {
        const responses = await Promise.all(pages.slice(first, first + 5).map(block =>
          this.get(endpoint + "?anime_id=" + id + "&block=" + block + "&order=ASC", url),
        ));
        for (const response of responses) {
          if (typeof response?.html !== "string") throw new Error("AnimeYT no devolvió los episodios.");
          addEpisodes(response.html, episodes);
        }
      }
    }

    const urls = [...episodes.values()].sort((a, b) => {
      const number = entry => Number(entry.name.replace("Episodio ", "").replace(",", "."));
      return (number(a) || 0) - (number(b) || 0);
    });
    if (!urls.length && url.startsWith(base + "/pelicula/")) urls.push({ name: "Película", url });
    return { title, cover, desc, episodes: urls.length ? [{ title: "Episodios", urls }] : [] };
  }

  async watch(url) {
    const address = siteUrl(url);
    if (!address) throw new Error("El enlace no pertenece a AnimeYT.");
    return { type: "browser", url: address, headers: {} };
  }
}

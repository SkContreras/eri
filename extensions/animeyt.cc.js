// ==JiruHubExtension==
// @name         AnimeYT
// @package      animeyt.cc
// @version      v0.2.1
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
  const match = tag.match(new RegExp("\\s" + name + "\\s*=\\s*([\"'])(.*?)\\1", "i"));
  return plain(match?.[2]);
}

function siteUrl(value) {
  if (!value || /[\s\\]/.test(value)) return "";
  const url = value.startsWith("/") && !value.startsWith("//") ? base + value : value;
  return url.startsWith(base + "/") ? url : "";
}

function meta(html, name) {
  const tag = (html.match(/<meta\b[^>]*>/gi) || []).find(t => attr(t, "property") === name);
  return attr(tag, "content");
}

function cards(html) {
  const results = new Map();
  for (const [card] of html.matchAll(/<article\b[^>]*class=["'][^"']*\baniyt-anime-card\b[^"']*["'][^>]*>[\s\S]*?<\/article>/gi)) {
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

function addEpisodes(html, episodes, page) {
  const slug = page.match(/\/tv\/([^/?#]+)/)?.[1];
  function add(link, label) {
    const url = siteUrl(attr(link, "href"));
    const number = label.match(/\b(?:EP(?:isodio)?|cap(?:[ií]tulo)?)\.?\s*#?\s*(\d+(?:[.,]\d+)?)/i)?.[1]
      || url.match(/-(?:capitulo|episodio)-(\d+(?:\.\d+)?)\/?$/i)?.[1];
    if (!url || episodes.has(url) || (!number && !label)) return;
    const row = {name: number ? "Episodio " + number : label, url};
    if (number && /^\d+$/.test(number)) row.episodeNumber = Number(number);
    episodes.set(url, row);
  }
  for (const [card] of html.matchAll(/<article\b[^>]*\baniyt-episode-card\b[^>]*>[\s\S]*?<\/article>/gi)) {
    const link = card.match(/<a\b[^>]*\baniyt-episode-media\b[^>]*>/i)?.[0];
    const code = card.match(/<(\w+)\b[^>]*\baniyt-card-code\b[^>]*>([\s\S]*?)<\/\1>/i);
    add(link, plain(code?.[2]) || attr(link, "title"));
  }
  // The compact episode list also occurs without article/card wrappers.
  for (const [, link, content] of html.matchAll(/(<a\b[^>]*>)([\s\S]*?)<\/a>/gi)) {
    const url = siteUrl(attr(link, "href"));
    const match = /^https:\/\/animeyt\.cc\/\d+\/anime\/([^/]+)-(?:capitulo|episodio)-\d+(?:\.\d+)?\/?$/i.exec(url);
    if (match && slug && match[1] === slug) {
      add(link, plain(content));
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
    url = siteUrl(url);
    if (!url) throw new Error("El enlace no pertenece a AnimeYT.");
    const html = await this.get(url);
    const title = plain(html.match(/<h1\b[^>]*>([\s\S]*?)<\/h1>/i)?.[1]) || meta(html, "og:title");
    if (!title) throw new Error("AnimeYT no devolvió la ficha.");
    const cover = meta(html, "og:image");
    const desc = meta(html, "og:description");
    const episodes = new Map();
    addEpisodes(html, episodes, url);

    const controls = html.match(/<(?:section|div)\b[^>]*\bdata-abismo-episode-browser\b[^>]*>/i)?.[0];
    const blocks = Number(attr(controls, "data-blocks"));
    const id = attr(controls, "data-anime-id");
    const endpoint = siteUrl(attr(controls, "data-endpoint"));
    if (blocks > 1 && /^\d+$/.test(id) && endpoint) {
      const select = html.match(/<select\b[^>]*name=["']ep_bloque["'][^>]*>([\s\S]*?)<\/select>/i)?.[1] || "";
      const pages = [...new Set((select.match(/<option\b[^>]*>/gi) || [])
        .filter(tag => !/\bselected\b/i.test(tag))
        .map(tag => attr(tag, "value")).filter(value => /^\d+$/.test(value)))].slice(0, 40);
      let failure;
      for (let first = 0; first < pages.length; first += 4) {
        await Promise.all(pages.slice(first, first + 4).map(async block => {
          try {
            const response = await this.get(endpoint + "?anime_id=" + id + "&block=" + block + "&order=ASC", url);
            const fragment = typeof response === "string" ? response : response?.html ?? response?.data?.html;
            if (!fragment) throw new Error("AnimeYT no devolvió los episodios.");
            addEpisodes(fragment, episodes, url);
          } catch (error) { failure = error; }
        }));
      }
      if (!episodes.size && failure) throw failure;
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

// ==JiruHubExtension==
// @name         Katanime
// @package       katanime.net
// @version       v0.1.3
// @author       サメeri
// @lang         es
// @type         bangumi
// @license      MIT
// @webSite      https://katanime.net
// @icon          https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/katanime.net.png
// ==/JiruHubExtension==

const base = "https://katanime.net";

function decode(text = "") {
  const entities = { amp: "&", quot: '"', apos: "'", lt: "<", gt: ">", nbsp: " " };
  return text.replace(/&(#x[0-9a-f]+|#\d+|\w+);/gi, (entity, key) => {
    if (!key.startsWith("#")) return entities[key] ?? entity;
    const code = key[1].toLowerCase() === "x" ? parseInt(key.slice(2), 16) : Number(key.slice(1));
    return code <= 0x10ffff ? String.fromCodePoint(code) : entity;
  }).trim();
}

function attr(tag, name) {
  return decode(tag?.match(new RegExp('\\s' + name + '="([^"]*)"'))?.[1]);
}

function absolute(url) {
  if (url.startsWith("https://")) return url;
  if (url.startsWith("//")) return "https:" + url;
  return url.startsWith("/") ? base + url : "";
}

function eriIdioma(html) {
  const text = String(html || "");
  const tags = text.match(/<title\b[^>]*>[^<]*|<meta\b[^>]*(?:og:title|twitter:title|name="title")[^>]*>|<div\s+class="tab-item-name"[^>]*>[^<]*|data-language=["'][\w-]+|[?;]lang=[\w-]+/gi) || [];
  const t = tags.join(" ").replace(/[_-]/g," ");
  const labels = [];
  if (/\b(?:sub(?:titulado|titulada|bed)?|subs)\b/i.test(t)) labels.push("Subtitulado");
  if (/\b(?:latino|latina|lat|es 419)\b/i.test(t)) labels.push("Latino");
  if (/\b(?:castellano|es es)\b/i.test(t)) labels.push("Castellano");
  if (labels.length===0 && /\b(?:doblado|dub|dubbed)\b/i.test(t)) labels.push("Doblado");
  return labels.join(" / ");
}
async function eriMarcar(ctx,urls,read) {
  const known = ctx.eriIdiomas || (ctx.eriIdiomas = new Map());
  const first = urls[0];
  if (first && !known.has(first.url)) {
    try { known.set(first.url,eriIdioma(await read(first.url))); } catch (_) {}
  }
  for (const e of urls) {
    const label = known.get(e.url);
    if (label && !e.name.endsWith(" · "+label)) e.name += " · "+label;
  }
  if (known.size>300) known.clear();
}

export default class extends Extension {
  get(url, referer = base + "/") {
    return this.request("", { timeoutMs: 8000, headers: { "Miru-Url": url, Referer: referer } });
  }

  cards(html) {
    const items = new Map();
    for (const link of html.matchAll(/(<a\b[^>]*href="(?:https:\/\/katanime\.net)?\/anime\/[^"/?#]+\/?")[^>]*>([\s\S]*?)<\/a>/gi)) {
      const url = absolute(attr(link[1], "href"));
      const image = link[2].match(/<img\b[^>]+>/i)?.[0];
      const title = attr(image, "alt");
      if (title && url && !items.has(url)) {
        items.set(url, { title, url, cover: absolute(attr(image, "data-src") || attr(image, "src")) });
      }
    }
    return [...items.values()];
  }

  async list(path, page) {
    const html = await this.get(base + path);
    const current = html.match(/aria-current="page"[^>]*>\s*<span[^>]*>\s*(\d+)/i);
    if (page > 1 && Number(current?.[1]) !== page) return [];
    return this.cards(html);
  }

  latest(page) {
    const number = Math.max(1, Number(page) || 1);
    return this.list("/animes?p=" + number, number);
  }

  async popular(page) {
    if (Number(page) > 1) return [];
    return this.cards(await this.get(base + "/populares/"));
  }

  trending(page) {
    return this.popular(page);
  }

  search(query, page) {
    if (!query.trim()) return this.latest(page);
    const number = Math.max(1, Number(page) || 1);
    return this.list("/buscar?q=" + encodeURIComponent(query.trim()) + "&p=" + number, number);
  }

  async detail(url) {
    const html = await this.get(url);
    const title = decode(html.match(/<h1\b[^>]*class="anime-title"[^>]*>([^<]*)/i)?.[1]);
    if (!title) throw new Error("Katanime no devolvió la ficha del anime.");
    const coverTag = html.match(/class="hero-cover"[^>]*>\s*(<img\b[^>]*>)/i)?.[1];
    const desc = decode(html.match(/class="anime-synopsis"[^>]*>([\s\S]*?)<\/p>/i)?.[1]?.replace(/<[^>]+>/g, " "));
    const grid = html.match(/<div\b[^>]*class="[^"]*episodes-grid[^"]*"[^>]*>/i)?.[0];
    const endpoint = absolute(attr(grid, "data-url"));
    const token = attr(html.match(/<meta\s+name="csrf-token"[^>]*>/i)?.[0], "content");
    const episodes = new Map();
    if (endpoint && token) {
      let page = 1;
      let lastPage;
      do {
        const { ep } = await this.request("", {
          method: "POST",
          timeoutMs: 8000,
          headers: {
            "Miru-Url": endpoint,
            Referer: url,
            "X-Requested-With": "XMLHttpRequest",
            "Content-Type": "application/x-www-form-urlencoded",
            Accept: "application/json",
          },
          data: "_token=" + encodeURIComponent(token) + "&pagina=" + page,
        });
        if (!Array.isArray(ep?.data) || Number(ep.current_page) !== page) {
          throw new Error("Katanime devolvió una página de episodios inesperada.");
        }
        for (const episode of ep.data) {
          const link = absolute(episode.url || "");
          if (link) episodes.set(link, { name: "Episodio " + episode.numero, url: link,
            ...(/^[1-9]\d*$/.test(String(episode.numero)) && Number.isSafeInteger(+episode.numero)
              ? { episodeNumber: +episode.numero } : {}),
          });
        }
        lastPage = Number(ep.last_page);
        page++;
      } while (page <= lastPage);
    }
    await eriMarcar(this,[...episodes.values()],u=>this.get(u,url));
    return {
      title, cover: absolute(attr(coverTag, "data-src") || attr(coverTag, "src")), desc,
      episodes: episodes.size ? [{ title: "Episodios", urls: [...episodes.values()] }] : [],
    };
  }

  async watch(url) {
    const html = await this.get(url);
    (this.eriIdiomas ||= new Map()).set(url,eriIdioma(html));
    const section = html.match(/<section\b[^>]*id="player_section"[^>]*>/i)?.[0];
    const endpoint = absolute(attr(section, "data-player-uri"));
    const players = html.matchAll(/<li\b[^>]*data-lang="([^"]+)"[^>]*>\s*(<a\b[^>]*data-player="[^"]+"[^>]*>)/gi);
    for (const [, language, player] of players) {
      if (!endpoint || language !== attr(section, "data-default-lang")) continue;
      if (attr(player, "data-player-name").toLowerCase() !== "mp4upload") continue;
      try {
        const frame = endpoint + "?url=" + encodeURIComponent(attr(player, "data-player"));
        const encrypted = (await this.get(frame, url)).match(/\bvar\s+e\s*=\s*'([^']+)'/)?.[1];
        if (!encrypted) continue;
        const payload = JSON.parse(encrypted);
        // El reproductor web publica el formato y la clave de su iframe.
        const salt = CryptoJS.enc.Hex.parse(payload.s);
        const ciphertext = CryptoJS.enc.Base64.parse(payload.ct);
        const decoded = CryptoJS.AES.decrypt({ ciphertext, salt }, "hanabi", {
          iv: CryptoJS.enc.Hex.parse(payload.iv),
        }).toString(CryptoJS.enc.Utf8);
        const embed = absolute(JSON.parse(decoded));
        if (!/^https:\/\/www\.mp4upload\.com\//i.test(embed)) continue;
        const body = await this.get(embed, frame);
        const stream = body.match(/\bsrc=["'](https:\/\/[^"'\s]+\.mp4(?:\?[^"'\s]*)?)["']/i)?.[1];
        if (stream) return { type: "mp4", url: decode(stream), headers: { Referer: embed } };
      } catch (_) {
        // Abrir la página del episodio si el servidor nativo no responde.
      }
    }
    return { type: "browser", url };
  }
}

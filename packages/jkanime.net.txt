// ==JiruHubExtension==
// @name         JKAnime
// @package       jkanime.net
// @version       v0.2.10
// @author       サメeri
// @lang         es
// @type         bangumi
// @license      MIT
// @webSite      https://jkanime.net
// @icon          https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/jkanime.net.png
// ==/JiruHubExtension==

const base = "https://jkanime.net";

function clean(text) {
  return text.replace(/&amp;/g, "&").replace(/&quot;/g, '"').replace(/&#39;/g, "'").trim();
}

// <eri:urls>
// Generado desde tools/extensions/native/urls.js
function publicServer(url) {
  if (typeof url !== "string" || url.length > 8192 || /[\s\\<>"'\x00-\x1f\x7f]/.test(url)) return false;
  const host = /^https:\/\/((?:[a-z0-9-]+\.)+[a-z]{2,63})(?::443)?(?=\/|[?#]|$)/i.exec(url);
  return !!host && !/\.(?:localhost|local|internal|lan|home|arpa)$/i.test(host[1]);
}

function directType(url) {
  if (/^https:\/\/(?:www\.)?(?:streamtape\.[a-z]+|mega\.nz|mega\.co\.nz|(?:www\.)?mediafire\.com)\//i.test(url)) return "";
  const path = url.split(/[?#]/, 1)[0];
  return /\.mp4$/i.test(path) ? "mp4" : /\.m3u8$/i.test(path) ? "hls" : "";
}

function webOnly(url) {
  return /^https:\/\/(?:[\w-]+\.)*mega\.(?:nz|co\.nz)(?:[/:?#]|$)/i.test(url);
}

// Keep MEGA in the server menu. Only the host can open the SDK stream.
function eriPlayerLink(url) {
  if (!webOnly(url)) return url;
  const match=/^https:\/\/(?:www\.)?mega\.(?:co\.)?nz\/(?:#!|embed\/!|(?:file|embed)\/)([A-Za-z0-9_-]{8})[!#]([A-Za-z0-9_-]{43})$/.exec(url);
  return match ? "https://mega.nz/embed/"+match[1]+"#"+match[2] : url;
}
// </eri:urls>
// <eri:media>
// Generado desde tools/extensions/native/media.js
const eriHost = url => /^https:\/\/([a-z0-9.-]+)(?::443)?(?=[/?#]|$)/i.exec(url)?.[1].toLowerCase() || "";
function eriClean(value) {
  return String(value || "").replace(/\\\//g,"/").replace(/&amp;|&#38;|\\u0026/gi,"&").trim();
}
function eriMedia(url, referer) {
  if (typeof url !== "string") return null;
  const type = directType(url);
  const guarded = type === "mp4" && !url.includes("#") &&
    /^https:\/\/[^/]+:183\//i.test(url) && publicServer(url.replace(":183/", "/"));
  if (!type || (!guarded && !publicServer(url))) return null;
  return {type,url,headers:{Referer:referer},...(guarded ? {downloadAllowed:false} : {})};
}
function eriLiteral(html, referer) {
  if (typeof html !== "string") return null;
  // Only player fields and media tags. Never execute a provider's JavaScript.
  const fields = /(?:<(?:video|source)\b[^>]*?\s(?:data-)?src\s*=|(?:^|[{\s,])["']?(?:src|file|url)["']?\s*:)\s*["']([^"'<>\s]+)["']/gi;
  for (const [,raw] of html.matchAll(fields)) {
    let url = eriClean(raw);
    if (url.startsWith("//")) url = "https:" + url;
    if (url.startsWith("/") && eriHost(referer)) url = "https://" + eriHost(referer) + url;
    const media = eriMedia(url, referer);
    if (media) return media;
  }
  return null;
}
// </eri:media>

export default class extends Extension {
  async html(url, referer = base + "/") {
    return this.request("", { headers: { "Miru-Url": url, Referer: referer } });
  }

  async latest(page) {
    const number = Math.max(1, Number(page) || 1);
    const html = await this.html(base + "/directorio?p=" + number);
    const match = html.match(/\bvar\s+animes\s*=\s*(\{[^\n]+\});/);
    if (!match) throw new Error("No se pudo leer el directorio de JKAnime.");
    const catalog = JSON.parse(match[1]);
    if (!catalog || !Array.isArray(catalog.data) ||
        !Number.isSafeInteger(Number(catalog.current_page)) || Number(catalog.current_page) < 1) {
      throw new Error("Respuesta inesperada al cargar el directorio de JKAnime.");
    }
    if (Number(catalog.current_page) !== number) return [];
    return catalog.data.map(item => ({
      title: clean(item.title), url: item.url, cover: item.image
    }));
  }

  async search(query, page) {
    if (!query.trim() || Number(page) > 1) return [];
    const html = await this.html(base + "/buscar/" + encodeURIComponent(query.trim()) + "/");
    const items = [];
    for (const card of html.split('class="anime__item"').slice(1)) {
      const link = card.match(/<h5>\s*<a\s+href="(https:\/\/jkanime\.net\/[\w-]+\/)"[^>]*>([^<]+)</i);
      const image = card.match(/data-setbg="([^"]+)"/);
      if (link) items.push({ title: clean(link[2]), url: link[1], cover: image ? image[1] : "" });
    }
    return items;
  }

  async detail(url) {
    const html = await this.html(url);
    const meta = key => clean((html.match(new RegExp('(?:property|name)="' + key + '" content="([^"]*)"')) || [0, ""])[1]);
    const cover = meta("og:image");
    const imageRoot = cover.match(/^(https:\/\/[^/]+\/assets\/images\/animes)\/image\//)?.[1];
    const last = html.match(/href="[^"]*\/([1-9]\d{0,3})\/"\s+id="uep"/);
    const finished = /class="[^"]*\bfinished\b[^"]*"[^>]*>\s*Concluido/i.test(html);
    // Completed series expose the total even when the session-dependent
    // thumbnail request fails. An airing show's total may include future episodes.
    const count = finished && (
      html.match(/<dt\b[^>]*>\s*Episodios:?\s*<\/dt>\s*<dd\b[^>]*>\s*([1-9]\d{0,3})\s*<\/dd>/i) ||
      html.match(/<span\b[^>]*class="[^"]*\banime-tag\b[^"]*"[^>]*>\s*([1-9]\d{0,3})\s*episodios?\s*<\/span>/i) ||
      html.match(/<span>\s*Episodios:\s*<\/span>\s*([1-9]\d{0,3})\s*<\/li>/i)
    );
    const numbered = last || count;
    const urls = [];
    let hasEpisodeData = Boolean(numbered);
    for (let n = 1; numbered && n <= Number(numbered[1]); n++) {
      urls.push({ name: "Episodio " + n, episodeNumber: n, url: url + n + "/" });
    }
    const endpoint = html.match(/https:\/\/jkanime\.net\/ajax\/episodes\/\d+\//);
    const token = html.match(/name="csrf-token"\s+content="([^"]+)"/);
    if (endpoint && token && (!numbered || imageRoot)) {
      try {
        let page = 1;
        let lastPage;
        do {
          const raw = await this.request("", {
            method: "POST",
            headers: {
              "Miru-Url": endpoint[0] + page,
              "Content-Type": "application/x-www-form-urlencoded",
              "X-Requested-With": "XMLHttpRequest",
              Referer: url
            },
            data: "_token=" + encodeURIComponent(token[1]),
            timeoutMs: 5000
          });
          const result = typeof raw === "string" ? JSON.parse(raw) : raw;
          if (!Array.isArray(result.data) || Number(result.current_page) !== page) {
            throw new Error("Respuesta inesperada al cargar los episodios de JKAnime.");
          }
          hasEpisodeData = true;
          lastPage = Number(result.last_page);
          if (!Number.isSafeInteger(lastPage) || lastPage < page) {
            throw new Error("Paginación de episodios inesperada en JKAnime.");
          }
          for (const item of result.data) {
            const number = Number(item.number);
            const episode = numbered ? urls[number - 1] : {
              name: "Episodio " + item.number, url: url + item.number + "/"
            };
            if (!episode) continue;
            if (Number.isSafeInteger(number) && number > 0) episode.episodeNumber = number;
            if (imageRoot && typeof item.image === "string" && /^[\w-]+\.(?:jpe?g|png|webp)$/i.test(item.image)) {
              episode.thumbnail = imageRoot + "/video/image_thumb/" + item.image;
            }
            if (!numbered) urls.push(episode);
          }
          page++;
        } while (page <= lastPage && (!numbered || page <= urls.length));
      } catch (error) {
        // A series with known numbering remains playable if artwork is unavailable.
        if (!numbered) throw error;
      }
    }
    const title = meta("og:title").split(" - anime ")[0];
    if (!hasEpisodeData) {
      throw new Error("No se pudo leer el detalle o la lista de episodios de JKAnime.");
    }
    const audio = meta("og:title").match(/\b(sub español|subtitulado|latino|castellano|doblado)\b/i)?.[1];
    return { title, cover, desc: meta("description"),
      episodes: urls.length ? [{ title: audio || "Episodios", ...(audio ? {audioLabel: audio} : {}), urls }] : [] };
  }

  async watch(url) {
    const selected = url.startsWith(base + "/jkplayer/");
    const referer = selected ? this._playerPages?.get(url) || base + "/" : url;
    const players = new Map();
    if (selected) {
      players.set("Opción", url);
    } else {
      const html = await this.html(url);
      const title = html.match(/<title[^>]*>([^<]+)<\/title>/i)?.[1] || "";
      const audio = /\b(?:latino|castellano|doblado|dub)\b/i.test(title) ? ""
        : /\b(?:sub espa[nñ]ol|subtitulado)\b/i.test(title) ? "SUB · " : "";
      this._playerPages = new Map();
      const seen = new Set();
      const labels=new Map();
      for(const [,number,text] of html.matchAll(/<a\b[^>]*id="btn-show-(\d+)"[^>]*>([^<]{1,42})<\/a>/gi)){
        const label=clean(text).trim();
        if (label) labels.set(number,label);
      }
      const frames = /video\[(\d+)\]\s*=\s*'<iframe[^>]+src="(https:\/\/jkanime\.net\/jkplayer\/[^"]+)"/g;
      for (const [, index, address] of html.matchAll(frames)) {
        const player = clean(address);
        if (seen.has(player) || players.size >= 20) continue;
        seen.add(player);
        this._playerPages.set(player, url);
        const key=audio + (labels.get(index) || "Opción " + (players.size + 1));
        players.set(players.has(key) ? key+" "+(players.size+1) : key,player);
      }
    }
    const alternatives = selected ? {} : { "X-Servers": JSON.stringify(Object.fromEntries(players)) };
    for (const [name, player] of players) {
      try {
        const body = await this.html(player, referer);
        const native=eriLiteral(body,player);
        if (native) return {...native,...(!selected?{serverChoices:Object.fromEntries(players)}:{}),headers:{
          ...native.headers,Origin:base,...alternatives,...(!selected?{"X-Primary-Server":name}:{})}};
      } catch (_) { /* Probar el siguiente reproductor de la página. */ }
    }
    if (!selected && players.size) return { type: "browser", url, headers: alternatives };
    return {type:"browser",url};
  }
}

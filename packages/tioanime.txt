// ==JiruHubExtension==
// @name         TioAnime
// @version       v0.2.13
// @author       サメeri
// @lang         es
// @license      MIT
// @icon          https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/tioanime.png
// @package       tioanime
// @type         bangumi
// @webSite      https://tioanime.com
// @description  Anime en español Latino vía TioAnime (scraping directo)
// ==/JiruHubExtension==
// Autoría original: JiruHub

const UA =
  "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36";

// Enlaces directos primero. Los servidores web quedan para selección manual.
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
// <eri:voe>
// Generado desde tools/extensions/native/voe.js
// Adaptador de Voe del lector TioAnime de JiruHub (MIT).
class EriVoe {
  constructor(read,page) { this.read=read; this.page=page; }
  _base() { return "https://" + eriHost(this.page); }
  _get(url,ref) { return publicServer(url) ? this.read(url,ref) : ""; }
  _err() { return null; }
  async _watchVoe(embedUrl) {
    let playerUrl = embedUrl;
    let html = await this._get(playerUrl, await this._base() + "/");
    if (typeof html !== "string" || !html) return this._err("voe-page");
    const redirect = html.match(/window\.location\.href\s*=\s*['"](https:\/\/[^'"\s]+)['"]/i);
    if (redirect && redirect[1] !== playerUrl) {
      playerUrl = redirect[1];
      html = await this._get(playerUrl, embedUrl);
    }
    if (typeof html !== "string" || !html) return this._err("voe-page");
    // El reproductor incluye una URL de muestra fuera de su configuración JSON.
    const scripts = /<script\b[^>]*\btype=["']application\/json["'][^>]*>([\s\S]*?)<\/script>/gi;
    let script;
    while ((script = scripts.exec(html)) !== null) {
      try {
        const entry = JSON.parse(script[1]);
        if (!Array.isArray(entry) || typeof entry[0] !== "string") continue;
        const config = this._voeConfig(entry[0]);
        const headers = { Referer: playerUrl };
        if (publicServer(config.direct_access_url)) {
          return { type: "mp4", url: config.direct_access_url, headers };
        }
        if (publicServer(config.source)) return { type: "hls", url: config.source, headers };
      } catch (_) {
        // Puede haber otros bloques JSON en la página.
      }
    }
    return this._err("voe-source");
  }

  _voeConfig(value) {
    const rotated = value.replace(/[a-z]/gi, (c) => {
      const first = c <= "Z" ? 65 : 97;
      return String.fromCharCode(first + (c.charCodeAt(0) - first + 13) % 26);
    });
    const data = rotated.replace(/@\$|\^\^|~@|%\?|\*~|!!|#&|_/g, "");
    const unpack = (s) => CryptoJS.enc.Base64.parse(s).toString(CryptoJS.enc.Latin1);
    const reversed = Array.from(unpack(data), c => String.fromCharCode(c.charCodeAt(0) - 3));
    return JSON.parse(unpack(reversed.reverse().join("")));
  }

}
// </eri:voe>
// <eri:players>
// Generado desde tools/extensions/native/players.js
function yourUploadVideo(url) {
  return typeof url === "string" && url.length <= 8192 &&
    !/[\s\\<>"'#\x00-\x1f\x7f]/.test(url) &&
    /^https:\/\/vidcache\.net:8161\/[^?]+\.mp4(?:\?.*)?$/i.test(url);
}
function eriAttr(tag, name) {
  return eriClean(new RegExp("\\s"+name+"\\s*=\\s*([\"'])(.*?)\\1","i").exec(tag)?.[2]);
}
async function eriPage(ctx,url,referer) {
  if (!publicServer(url)) return "";
  const body = await ctx.request("",{timeoutMs:4800,headers:{"Miru-Url":url,Referer:referer}});
  return typeof body === "string" ? body : "";
}
async function eriOK(html, url, read) {
  for (const [,,raw] of html.matchAll(/\bdata-options=(["'])(.*?)\1/gi)) {
    try {
      const data = JSON.parse(raw.replace(/&quot;|&#34;/g,'"').replace(/&amp;/g,'&'));
      const metadata = data.flashvars?.metadata;
      const info = typeof metadata === "string" ? JSON.parse(metadata) : metadata;
      for (const candidate of [info?.hlsMasterPlaylistUrl,info?.ondemandHls]) {
        if (!publicServer(candidate) || directType(candidate)!=="hls") continue;
        try {
          const manifest=await read(candidate,url);
          if (typeof manifest==="string" && manifest.trimStart().startsWith("#EXTM3U"))
            return {type:"hls",url:candidate,headers:{Referer:url}};
        } catch (_) {}

      }
      for (const v of info?.videos || []) {
        if (publicServer(v.url) && /^video\/mp4$/i.test(v.contentType || ""))
          return {type:"mp4",url:v.url,headers:{Referer:url}};
      }
    } catch (_) {}
  }
  return null;
}
async function eriResolve(ctx,url,page,read) {
  const media = eriMedia(url,page);
  if (media) return media;
  if (!publicServer(url) || webOnly(url)) return null;
  const host = eriHost(url);
  const get = read || ((u,r)=>eriPage(ctx,u,r));
  if (/^(?:www\.)?voe\.sx$/.test(host)) {
    const player = new EriVoe(get, page);
    const result = await player._watchVoe(url);
    return publicServer(result?.url) ? result : null;
  }
  if (/^(?:www\.)?streamtape\./.test(host)) return null;
  const html = await get(url,page);
  if (typeof html !== "string") return null;
  if (/(?:^|\.)ok\.ru$/.test(host)) return eriOK(html,url,get);
  return eriPlayerMedia(ctx,html,url);
}
async function eriPlayerMedia(ctx,html,url) {
  if (/^(?:www\.)?yourupload\.com$/.test(eriHost(url))) {
    const raw=eriClean(html.match(/\bfile\s*:\s*["']([^"']+)["']/i)?.[1] ||
      html.match(/["'](https:\/\/vidcache\.net:8161\/[^"']+)["']/i)?.[1]);
    if (yourUploadVideo(raw) && String(await ctx.getSetting?.("youruploadNative"))==="true")
      return {type:"mp4",url:raw,downloadAllowed:false,headers:{Referer:url,Origin:"https://www.yourupload.com"}};
  }
  return eriLiteral(html,url);
}
function eriLabel(url) {
  if (webOnly(url)) return "Mega";
  const host=eriHost(url).replace(/^www\./,"");
  return ({"voe.sx":"Voe","mp4upload.com":"MP4Upload","yourupload.com":"YourUpload",
    "archive.org":"Archive.org","mega.nz":"Mega","ok.ru":"OK.ru","ytplay.rpmvid.com":"RPMvid",
    "player.abyssplayer.com":"AbyssPlayer","bysesukior.com":"Byse"})[host] || host;
}
function eriOrder(url) {
  if (directType(url)) return 0;
  if (webOnly(url) || /^(?:www\.)?streamtape\./.test(eriHost(url))) return 9;
  return ({"MP4Upload":1,"Voe":2,"OK.ru":3,"YourUpload":4})[eriLabel(url)] || 5;
}
// </eri:players>
// <eri:priority>
// Generado desde tools/extensions/native/priority.js
const PRIORITY = [
  /voe/i, /yourupload/i, /mp4upload/i,
  /ok\.?ru/i,
  /filemoon|filemoon\.sx/i,
  /streamtape/i,

  /dood/i,
  /mixdrop/i,
  /hqq|netu/i,
];

function nativeResult(result) {
  if (!result || !["mp4", "hls"].includes(result.type)) return false;
  return publicServer(result.url) || eriMedia(result.url,"")?.downloadAllowed === false || (result.type === "mp4" &&
    result.downloadAllowed === false && yourUploadVideo(result.url));
}
// </eri:priority>

export default class extends Extension {
  async load() {
    this.registerSetting({
      title: "Dominio de TioAnime",
      key: "tioanime",
      type: "input",
      description: "Dominio base del sitio (cámbialo si cambian de dominio)",
      defaultValue: "https://tioanime.com",
    });
// <eri:setting>
// Generado desde tools/extensions/native/setting.js
    this.registerSetting({
      title: "YourUpload nativo (escritorio)",
      key: "youruploadNative",
      type: "toggle",
      description: "Permite MP4 de vidcache.net por el puerto 8161. Solo para la extensión del repositorio oficial en escritorio. Deja esta opción apagada en Microsoft Store o al importar un archivo.",
      defaultValue: "false",
    });
// </eri:setting>
  }

  async createFilter() {
    return {};
  }

  // ---------- utilidades ----------

  async _base() {
    let b = await this.getSetting("tioanime");
    b = String(b || "").trim();
    if (!b) b = "https://tioanime.com";
    if (!/^https?:\/\//i.test(b)) b = "https://" + b;
    return b.replace(/\/+$/, "");
  }

  _abs(url, base) {
    const u = String(url || "").trim();
    if (!u) return "";
    if (/^https?:\/\//i.test(u)) return u;
    if (u.startsWith("//")) return "https:" + u;
    if (u.startsWith("/")) return base + u;
    return base + "/" + u;
  }

  async _get(url, referer, throwOnError = false) {
    const headers = {
      "Miru-Url": url,
      "User-Agent": UA,
      "Accept":
        "text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,*/*;q=0.8",
      "Accept-Language": "es-ES,es;q=0.9,en;q=0.8",
    };
    if (referer) headers["Referer"] = referer;
    try {
      return await this.request("", { headers, timeoutMs: 8000 });
    } catch (error) {
      if (throwOnError) throw error;
      return "";
    }
  }

  _refererFor(url) {
    return this._origin(url) || "https://tioanime.com/";
  }

  _err(tag, extra) {
    return { type: "hls", url: "error://" + tag, headers: extra || {} };
  }

  // ---------- listados ----------

  async latest(page) {
    const base = await this._base();
    const p = Number(page) > 0 ? Number(page) : 1;
    const html = await this._get(base + "/directorio?p=" + p, base + "/directorio", true);
    return this._parseList(html, base);
  }

  async search(kw, page) {
    const base = await this._base();
    const p = Number(page) > 0 ? Number(page) : 1;
    const q = encodeURIComponent(String(kw || "").trim());
    const html = await this._get(
      base + "/directorio?q=" + q + "&p=" + p,
      base + "/directorio",
      true
    );
    return this._parseList(html, base);
  }

  async trending(page) {
    return this.latest(page);
  }

  _parseList(html, base) {
    const out = [];
    if (!html || typeof html !== "string") {
      throw new Error("No se pudo leer el catálogo de TioAnime.");
    }
    const seen = new Set();
    const blocks =
      html.match(/<article[^>]*class="[^"]*anime[^"]*"[^>]*>[\s\S]*?<\/article>/gi) || [];
    for (const block of blocks) {
      const href =
        (block.match(/href="([^"]*\/anime\/[^"]+)"/i) || [])[1] ||
        (block.match(/href="([^"]+)"/i) || [])[1];
      const url = this._abs(href, base);
      if (!url || !/\/anime\//i.test(url) || seen.has(url)) continue;
      seen.add(url);

      const titleRaw =
        (block.match(/<h3[^>]*>([\s\S]*?)<\/h3>/i) || [])[1] ||
        (block.match(/<a[^>]*title="([^"]+)"/i) || [])[1] ||
        "";
      const title = this._clean(titleRaw);
      if (!title) continue;

      const img = block.match(/<img\b[^>]*>/i);
      const source = img && (img[0].match(/\sdata-src=["']([^"']+)["']/i) ||
        img[0].match(/\ssrc=["']([^"']+)["']/i));
      const cover = this._abs(source && source[1], base);

      const eps = (block.match(/<span[^>]*class="[^"]*episodes[^"]*"[^>]*>([\s\S]*?)<\/span>/i) || [])[1];
      const type = (block.match(/<span[^>]*class="[^"]*type[^"]*"[^>]*>([\s\S]*?)<\/span>/i) || [])[1];

      out.push({
        title,
        url,
        cover,
        indicator: eps ? this._clean(eps) : "",
        subIndicator: type ? this._clean(type) : "",
      });
    }
    // El sitio deja esta lista vacía cuando la búsqueda o página no tiene resultados.
    // Una página de error o un formato desconocido no es un catálogo vacío.
    if (!out.length && !/<ul\b[^>]*class=["'][^"']*\banimes\b[^"']*["'][^>]*>\s*<\/ul>/i.test(html)) {
      throw new Error("No se pudo leer el catálogo de TioAnime.");
    }
    return out;
  }

  _poster(html, base) {
    const images = html.match(/<img\b[^>]*>/gi) || [];
    for (const img of images) {
      const source = img.match(/\sdata-src=["']([^"']+)["']/i) ||
        img.match(/\ssrc=["']([^"']+)["']/i);
      if (source && /\/uploads\/portadas\//i.test(source[1])) {
        return this._abs(source[1], base);
      }
    }
    return "";
  }

  _clean(s) {
    return String(s || "")
      .replace(/<[^>]*>/g, " ")
      .replace(/&amp;/g, "&")
      .replace(/&quot;/g, '"')
      .replace(/&#39;/g, "'")
      .replace(/&nbsp;/g, " ")
      .replace(/\s+/g, " ")
      .trim();
  }

  // ---------- detalle ----------

  async detail(url) {
    const base = await this._base();
    const pageUrl = this._abs(url, base);
    const html = await this._get(pageUrl, base + "/directorio", true);
    if (!html || typeof html !== "string") {
      throw new Error("No se pudo leer el detalle de TioAnime.");
    }

    const titleRaw =
      (html.match(/<h1[^>]*class="[^"]*title[^"]*"[^>]*>([\s\S]*?)<\/h1>/i) || [])[1] ||
      (html.match(/<meta[^>]+property="og:title"[^>]+content="([^"]+)"/i) || [])[1] ||
      (html.match(/<title[^>]*>([\s\S]*?)<\/title>/i) || [])[1] ||
      "";
    const title = this._clean(titleRaw).replace(/\s*-\s*TioAnime\s*$/i, "");

    const coverRaw =
      (html.match(/<meta[^>]+property="og:image"[^>]+content="([^"]+)"/i) || [])[1] ||
      (html.match(/<img[^>]+class="[^"]*thumb[^"]*"[^>]+src="([^"]+)"/i) || [])[1] ||
      "";
    const cover = this._poster(html, base) || this._abs(coverRaw, base);

    const descRaw =
      (html.match(/<p[^>]*class="[^"]*sinopsis[^"]*"[^>]*>([\s\S]*?)<\/p>/i) || [])[1] || "";
    const description = this._clean(descRaw);

    const statusRaw =
      (html.match(/<span[^>]*class="[^"]*status[^"]*"[^>]*>([\s\S]*?)<\/span>/i) || [])[1] || "";
    const status = this._clean(statusRaw);

    const genres = [];
    const genreRe = /<a[^>]+href="[^"]*\/genero\/[^"]*"[^>]*>([\s\S]*?)<\/a>/gi;
    let gm;
    while ((gm = genreRe.exec(html)) !== null) {
      const g = this._clean(gm[1]);
      if (g && !genres.includes(g)) genres.push(g);
    }

    // Episodios: cualquier enlace /ver/ del documento.
    const episodes = [];
    const seen = new Set();
    const linkRe = /<a[^>]+href="([^"]*\/ver\/[^"]+)"[^>]*>([\s\S]*?)<\/a>/gi;
    let m;
    while ((m = linkRe.exec(html)) !== null) {
      const epUrl = this._abs(m[1], base);
      if (!epUrl || seen.has(epUrl)) continue;
      seen.add(epUrl);
      const num = Number((epUrl.split(/[?#]/)[0].match(/-(\d+)\/?$/) || [])[1] || 0);
      const label = this._clean(m[2]) || (num ? "Episodio " + num : "Episodio");
      episodes.push({ number: num, title: label, url: epUrl });
    }

    // Respaldo: var anime_info + var episodes del propio HTML.
    let hasEpisodeData = episodes.length > 0;
    if (!episodes.length) {
      const slug = (html.match(/var\s+anime_info\s*=\s*\[[^\]]*?,\s*"([^"]+)"/i) || [])[1];
      const arrRaw = (html.match(/var\s+episodes\s*=\s*(\[[^\]]*\])/i) || [])[1];
      if (slug && arrRaw) {
        try {
          const nums = JSON.parse(arrRaw);
          if (Array.isArray(nums)) {
            hasEpisodeData = true;
            for (const n of nums) {
              if ((typeof n !== "number" && typeof n !== "string") ||
                  !Number.isFinite(Number(n)) || Number(n) < 0 || String(n).trim() === "") {
                throw new Error("Numeración de episodios inesperada en TioAnime.");
              }
              const epUrl = base + "/ver/" + slug + "-" + n;
              if (seen.has(epUrl)) continue;
              seen.add(epUrl);
              episodes.push({ number: Number(n) || 0, title: "Episodio " + n, url: epUrl });
            }
          }
        } catch (_) {
          throw new Error("No se pudo leer la lista de episodios de TioAnime.");
        }
      }
    }

    if (!title || !hasEpisodeData) {
      throw new Error("No se pudo leer el detalle o la lista de episodios de TioAnime.");
    }

    episodes.sort((a, b) => a.number - b.number);

    const episodeGroups = episodes.length
      ? [{
          title: "Episodios",
          urls: episodes.map((episode, index) => ({
            name: episode.title || `Episodio ${episode.number || index + 1}`,
            ...(Number.isSafeInteger(episode.number) && episode.number > 0 &&
                !/\b(?:ova|oad|especial|special|recap|pel[ií]cula)\b/i.test(episode.title)
                ? {episodeNumber: episode.number} : {}),
            url: episode.url,
          })),
        }]
      : [];

    if (episodeGroups.length) await eriMarcar(this,episodeGroups[0].urls,u=>this._get(u,pageUrl));
    return { title, cover, desc: description, episodes: episodeGroups,
      status: /finalizado/i.test(status) ? "FINISHED" : /en emisi[oó]n/i.test(status) ? "RELEASING" : status };
  }

  // ---------- reproducción ----------

  async watch(url) {
    const base = await this._base();
    // JiruHub vuelve a llamar a watch con el enlace del servidor al cambiarlo.
    const pageUrl = this._abs(String(url).replace(/\\\//g, "/"), base);
    if (!/^https?:\/\//i.test(pageUrl)) return this._err("watch-page");
    if (this._origin(pageUrl) !== this._origin(base)) {
      const name = (this._serverNames || {})[pageUrl] || "";
      if (!publicServer(pageUrl)) return this._err("watch-server");
      try {
        const result = await this._extract(name, pageUrl);
        if (nativeResult(result)) return result;
      } catch (_) {}
      return { type: "browser", url: pageUrl };
    }
    const html = await this._get(pageUrl, base + "/directorio");
    if (!html || typeof html !== "string") return this._err("watch-page");

    (this.eriIdiomas ||= new Map()).set(pageUrl,eriIdioma(html));
    const servers = this._parseServers(html);
    if (!servers.length) return {type:"browser",url:pageUrl};
    // Use the episode's own language only. Recommendations and navigation
    // links elsewhere on this page can refer to other audio tracks.
    const title = html.match(/<meta\s+name=["']title["']\s+content=["']([^"']+)["']/i)?.[1] || "";
    const audio = /\b(?:latino|castellano|doblado|dub)\b/i.test(title) ? ""
      : /\b(?:sub espa[nñ]ol|subtitulado)\b/i.test(title) ? "SUB · " : "";

// <eri:list>
// Generado desde tools/extensions/native/list.js
    const valid = servers.filter(s=>publicServer(s.url) && s.name && s.name.length<=60 && !/[\x00-\x1f\x7f]/.test(s.name)).slice(0,32).map(s=>({...s,url:eriPlayerLink(s.url)}));
    if (!valid.length) return {type:"browser",url:pageUrl};
    const priority = ({ name, url }) => {
      if (webOnly(url)) return PRIORITY.length + 1;
      if (directType(url)) return -1;
      const rank = PRIORITY.findIndex(re => re.test(name) || re.test(this._origin(url)));
      return rank < 0 ? PRIORITY.length : rank;
    };
    valid.sort((a, b) => priority(a) - priority(b));
    this._serverNames = Object.fromEntries(valid.map(s => [s.url, s.name]));
    const serverChoices = Object.fromEntries(valid.map(s => [audio + s.name, s.url]));
    const referers = Object.fromEntries(valid.map(s => [audio + s.name, this._refererFor(s.url)]));
    const baseHeaders = {
      "X-Servers": JSON.stringify(serverChoices),
      "X-Server-Referers": JSON.stringify(referers),
    };

    const start = Date.now();
    for (const {name, url: embedUrl} of valid) {
      if (Date.now()-start>14000) break;
      if (webOnly(embedUrl)) continue;
      let result = null;
      try {
        result = await this._extract(name, embedUrl);
      } catch (_) {
        result = null;
      }
      if (nativeResult(result)) {
        return {
          type: result.type,
          browserFallbackUrl: pageUrl,
          ...(result.downloadAllowed === false ? {downloadAllowed: false} : {}),
          serverChoices,
          url: result.url,
          headers: {
            "Referer": referers[audio + name],
            ...(result.headers || {}),
            "X-Primary-Server": audio + name,
            ...baseHeaders,
          },
        };
      }
    }

    // Nada extraÃ­ble: devolvemos la lista para que se elija a mano.
    return {
      type: "browser",
      url: pageUrl,
      serverChoices,
      headers: { ...baseHeaders, "X-Primary-Server": audio + valid[0].name },
    };
  }
// </eri:list>

// <eri:parsed>
// Generado desde tools/extensions/native/parsed.js
  _parseServers(html) {
    const out = [];
    const add = (label, url) => {
      if (url.startsWith("//")) url = "https:" + url;
      if (!label || label.length > 60 || /[\x00-\x1f\x7f]/.test(label) ||
          !publicServer(url) || out.some(row => row.url === url)) return;
      let name = label, n = 1;
      while (out.some(row => row.name === name)) name = label + " " + (++n);
      out.push({ name, url });
    };
    const arr = (html.match(/(?:var|let|const)\s+videos\s*=\s*(\[[\s\S]*?\])\s*(?:;|<\/script>)/i) || [])[1];
    if (!arr) return out;

    const cleanUrl = (value) => String(value || "")
      // TioAnime serializa las barras como \/ dentro de var videos.
      .replace(/\\\//g, "/")
      .replace(/\\u0026/gi, "&")
      .replace(/\\x26/gi, "&")
      .replace(/&amp;/gi, "&")
      .trim();

    // La variable actual es JSON válido; JSON.parse también desescapa \/.
    try {
      const rows = JSON.parse(arr);
      if (Array.isArray(rows)) {
        for (const row of rows) {
          if (!Array.isArray(row)) continue;
          const name = this._clean(row[0]);
          const url = cleanUrl(row[1]);
          add(name, url);
        }
        return out;
      }
    } catch (_) {}

    // Respaldo para variantes de la página que no sean JSON estricto.
    const rowRe = /\[\s*"([^"]+)"\s*,\s*"([^"]+)"\s*(?:,\s*"?[^",\]]*"?\s*,\s*"?[^",\]]*"?\s*)?\]/g;
    let m;
    while ((m = rowRe.exec(arr)) !== null) {
      const name = this._clean(m[1]);
      const url = cleanUrl(m[2]);
      add(name, url);
    }
    return out;
  }
// </eri:parsed>
// <eri:mirrors>
// Generado desde tools/extensions/native/mirrors.js
  _origin(url) {
    const origin = String(url).match(/^https?:\/\/[^/?#]+/i);
    return origin ? origin[0].toLowerCase() + "/" : "";
  }

  _fromHtml(html,referer) { return eriLiteral(html,referer); }
  async _watchVoe(url) {
    return new EriVoe((u,r)=>this._get(u,r),await this._base())._watchVoe(url);
  }

  async _extract(name, url) {
    if (!publicServer(url) || webOnly(url)) return null;
    const page = await this._base() + "/";
    const direct = eriMedia(url,page);
    if (direct) return direct;
    const host = eriHost(url);
    if (/(^|\.)voe\.sx$/.test(host) || /\bvoe\b/i.test(name)) return this._watchVoe(url);
    if (/(^|\.)streamtape\.com$/.test(host)) return this._watchStreamtape(url);
    if (/^(?:www\.)?(?:doodstream\.com|dooodster\.com|dood\.(?:to|watch|so))$/.test(host)) return this._watchDood(url);
    if (/(^|\.)(?:hqq\.tv|netu\.tv)$/.test(host)) return this._watchNetu(url);
    const html = await this._get(url,this._refererFor(url));
    if (typeof html !== "string") return null;
    if (/(^|\.)ok\.ru$/.test(host)) return eriOK(html,url,(u,r)=>this._get(u,r));
    const found = await eriPlayerMedia(this,html,url);
    if (found) return found;
    const nested = html.match(/<(?:iframe|embed)\b[^>]*\ssrc=["'](https:\/\/[^"']+)["']/i)?.[1];
    if (nested && publicServer(nested) && nested !== url && eriOrder(nested)<5)
      return eriResolve(this,nested,url);
    return null;
  }
// </eri:mirrors>
// <eri:legacy>
// Generado desde tools/extensions/native/legacy.js
  async _watchStreamtape(embedUrl) {
    const html = await this._get(embedUrl, "https://streamtape.com/");
    if (!html) return this._err("streamtape");
    let link =
      (html.match(/id=["']ideoolink["'][^>]*>([^<]+)</i) || [])[1] ||
      (html.match(/id=["']robotlink["'][^>]*>([^<]+)</i) || [])[1];
    if (!link) return this._err("streamtape");
    link = link.replace(/^\s+|\s+$/g, "");
    if (link.includes("' + '")) {
      const parts = link.split("' + '").map((p) => p.replace(/['"]/g, ""));
      link = parts.join("");
    }
    if (link.startsWith("//")) link = "https:" + link;
    if (!/^https?:\/\//i.test(link)) link = "https:" + link;
    return {
      type: "mp4",
      url: link,
      headers: { "Referer": embedUrl, "Origin": "https://streamtape.com/" },
    };
  }

  async _watchDood(embedUrl) {
    const html = await this._get(embedUrl, this._refererFor(embedUrl));
    if (!html) return this._err("dood");
    const pass = (html.match(/pass_md5\/([^"']+)/i) || [])[1];
    const token = (html.match(/token=([^"'&]+)/i) || [])[1];
    if (!pass) return this._fromHtml(html, embedUrl) || this._err("dood");
    const host = this._origin(embedUrl).replace(/\/$/, "");
    const tokenPath = pass.split("/").slice(0, -1).join("/");
    const body = await this._get(host + "/pass_md5/" + pass, embedUrl);
    if (!body || typeof body !== "string") return this._err("dood");
    const rnd = Math.random().toString(36).slice(2, 12);
    const url = body.trim() + rnd + (token ? "?token=" + token + "&" : "?") + "ip=0.0.0.0&token=" + (token || tokenPath);
    return {
      type: "mp4",
      url,
      headers: { "Referer": embedUrl, "Origin": host + "/" },
    };
  }

  async _watchNetu(embedUrl) {
    const vid = (embedUrl.match(/[?&]vid=([A-Za-z0-9]+)/) || [])[1];
    let html = "";
    try {
      html = await this.request("", {
        method: "POST",
        headers: {
          "Miru-Url": "https://hqq.tv/player/embed_player.php?vid=" + (vid || ""),
          "Content-Type": "application/x-www-form-urlencoded",
          "User-Agent": UA,
          "Referer": embedUrl,
          "Origin": "https://hqq.tv",
        },
        body: "vid=" + (vid || "") + "&ads=1&b=1",
      });
    } catch (_) {}
    if (!html) html = await this._get(embedUrl, "https://hqq.tv/");
    const m =
      (html && html.match(/file\s*:\s*["']([^"']+\.m3u8[^"']*)/i)) ||
      (html && html.match(/file\s*:\s*["']([^"']+)["']/i));
    if (!m || !m[1]) return this._err("netu");
    const url = m[1].replace(/\\\//g, "/");
    return {
      type: /\.m3u8/i.test(url) ? "hls" : "mp4",
      url,
      headers: { "Referer": embedUrl, "Origin": "https://hqq.tv" },
    };
  }
// </eri:legacy>
}

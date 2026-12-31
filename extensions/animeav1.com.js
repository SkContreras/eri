// ==JiruHubExtension==
// @name         AnimeAV1
// @package       animeav1.com
// @version       v0.1.7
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

// A rejected primary discards the whole response, including the other mirrors.
// Only the guarded progressive MP4 player accepts port 183. Server menus and
// extension requests must still point to ordinary HTTPS pages.
function target(url) {
  if (publicServer(url)) return {guarded:false};
  return eriMedia(url,base)?.downloadAllowed===false ? {guarded:true} : null;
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

export default class extends Extension {
  async load() {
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

  async resolve(embed,referer) {
    return eriResolve(this,embed,referer,(u,r)=>this.get(u,r));
  }

  async watch(url) {
    if (!url.startsWith(base + "/media/")) {
      if (!target(url)) throw new Error("Servidor no válido.");
      try { return await this.resolve(url, base + "/") || { type: "browser", url }; }
      catch (_) { return { type: "browser", url }; }
    }

    const { embeds } = await this.data(url);
    const servers = new Map();
    for (const [language, options] of Object.entries(embeds || {})) {
      if (!Array.isArray(options) || !language.trim() || language.includes(" · ")) continue;
      for (const server of options) {
        if (servers.size >= 40) break;
        if (target(server?.url) &&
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
    const pages = [...servers].filter(([, url]) => !target(url).guarded);
    const serverChoices = Object.fromEntries(pages.map(([name,url])=>[name,eriPlayerLink(url)]));
    const list = name => ({
      "X-Servers": JSON.stringify(Object.fromEntries(
        pages.filter(([key]) => key.split(" · ")[0] === name.split(" · ")[0]),
      )),
    });
    const group = servers.keys().next().value?.split(" · ")[0];
    const start=Date.now();
    for (const [name, embed] of [...servers].sort((a,b)=>eriOrder(a[1])-eriOrder(b[1]))) {
      if (Date.now()-start>12000) break;
      if (name.split(" · ")[0] !== group) continue;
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

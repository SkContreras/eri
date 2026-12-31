// ==JiruHubExtension==
// @name         Katanime
// @package       katanime.net
// @version       v0.1.5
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
// <eri:selection>
// Generado desde tools/extensions/native/selection.js
async function eriPick(ctx,episode,items,referer=episode) {
  const choices=new Map(), seen=new Set();
  for (const item of items) {
    const url=eriPlayerLink(eriClean(item.url));
    if (!publicServer(url) || seen.has(url) || choices.size>=32) continue;
    const label=String(item.name || eriLabel(url)).replace(/[\x00-\x1f\x7f]/g," ").trim().slice(0,58);
    if (!label) continue;
    let name=label, i=1;
    while(choices.has(name)) name=label+" "+(++i);
    choices.set(name,url);
    seen.add(url);
  }
  if (!choices.size) return null;
  const sorted=[...choices].sort((a,b)=>eriOrder(a[1])-eriOrder(b[1]));
  const serverChoices=Object.fromEntries(sorted);
  const headers={"X-Servers":JSON.stringify(serverChoices),
    "X-Server-Referers":JSON.stringify(Object.fromEntries(sorted.map(([k])=>[k,referer])))};
  const memory=ctx._eriPages ||= new Map();
  for (const [,url] of sorted) memory.set(url,referer);
  while(memory.size>160) memory.delete(memory.keys().next().value);
  const start=Date.now();
  for (const [name,url] of sorted.slice(0,5)) {
    if (Date.now()-start>11500 || eriOrder(url)===9) break;
    try {
      const result=await eriResolve(ctx,url,referer);
      if (!result || !['mp4','hls'].includes(result.type) ||
          !(publicServer(result.url) || (result.downloadAllowed===false && (eriMedia(result.url,referer) || yourUploadVideo(result.url))))) continue;
      return {...result,serverChoices,browserFallbackUrl:episode,
        headers:{...result.headers,...headers,"X-Primary-Server":name}};
    } catch (_) {}
  }
  return {type:"browser",url:episode,headers,serverChoices};
}
async function eriSelected(ctx,url,root) {
  if (!publicServer(url)) return null;
  const previous=ctx._eriPages?.get(url);
  if (!previous && !/^(?:www\.)?(?:flixcloud\.cc|player\.zilla-networks\.com|animeav1\.uns\.bio|byselapuix\.com|streamtape\.com|mp4upload\.com|voe\.sx|yourupload\.com|ok\.ru|archive\.org|mega\.nz|bysesukior\.com|ytplay\.rpmvid\.com|player\.abyssplayer\.com)$/.test(eriHost(url))) return null;
  try {
    const media=await eriResolve(ctx,url,previous || root);
    if (media) return media;
  } catch (_) {}
  return {type:"browser",url};
}
// </eri:selection>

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
    const chosen=await eriSelected(this,url,base+"/");
    if (chosen) return chosen;
    const html = await this.get(url);
    (this.eriIdiomas ||= new Map()).set(url,eriIdioma(html));
    const section = html.match(/<section\b[^>]*id="player_section"[^>]*>/i)?.[0];
    const endpoint = absolute(attr(section, "data-player-uri"));
    const players = html.matchAll(/<li\b[^>]*data-lang="([^"]+)"[^>]*>\s*(<a\b[^>]*data-player="[^"]+"[^>]*>)/gi);
    const rows=[];
    const entries=[...players].filter(([,language])=>language===attr(section,"data-default-lang"));
    const rank=entry=>["mp4upload","voe","yourupload","okru","filemoon","streamtape","mega"].indexOf(attr(entry[2],"data-player-name").toLowerCase());
    const candidates=entries.filter(p=>rank(p)>=0).sort((a,b)=>rank(a)-rank(b)).slice(0,32);
    if (!endpoint || !endpoint.startsWith(base+"/")) return {type:"browser",url};
    const resolvePlayer=async ([,language,player])=>{

      const name=attr(player,"data-player-name");
      try {
        const frame = endpoint + "?url=" + encodeURIComponent(attr(player, "data-player"));
        const encrypted = (await this.get(frame, url)).match(/\bvar\s+e\s*=\s*'([^']+)'/)?.[1];
        if (!encrypted) return;
        const payload = JSON.parse(encrypted);
        // El reproductor web publica el formato y la clave de su iframe.
        const salt = CryptoJS.enc.Hex.parse(payload.s);
        const ciphertext = CryptoJS.enc.Base64.parse(payload.ct);
        const decoded = CryptoJS.AES.decrypt({ ciphertext, salt }, "hanabi", {
          iv: CryptoJS.enc.Hex.parse(payload.iv),
        }).toString(CryptoJS.enc.Utf8);
        const embed = absolute(JSON.parse(decoded));
        if (publicServer(embed)) return {name,url:embed};
      } catch (_) {
        // Abrir la página del episodio si el servidor nativo no responde.
      }
    };
    for(let i=0;i<candidates.length;i+=3) {
      const group=await Promise.all(candidates.slice(i,i+3).map(resolvePlayer));
      rows.push(...group.filter(Boolean));
    }
    return await eriPick(this,url,rows) || {type:"browser",url};
  }
}

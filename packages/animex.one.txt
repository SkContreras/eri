// ==JiruHubExtension==
// @name         AnimeX
// @package       animex.one
// @version       v0.1.6
// @author       サメeri
// @lang         en
// @type         bangumi
// @license      MIT
// @webSite      https://animex.one
// @icon          https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/animex.one.png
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
      results.set(item.anilistId, { anilistId: item.anilistId, title: title(item), cover: cover(item), url: base + "/anime/" + slug(item) });
    }
  }
  return [...results.values()];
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
    const route = /^(?:https:\/\/animex\.one)?(\/anime\/([a-z0-9-]+-\d+))\/?(?:[?#].*)?$/i.exec(url);
    if (!route) throw new Error("Enlace de AnimeX no válido.");
    const page = base + route[1], watch = base + "/watch/" + route[2] + "-episode-";
    const rows = new Map();
    let name, image, desc;
    const evidence = {anilistId: Number(route[2].split("-").pop())};
    function add(value, label, thumbnail) {
      if (!/^\d+(?:\.\d+)?$/.test(String(value))) return;
      const number = Number(value);
      if (!Number.isFinite(number) || rows.has(number)) return;
      const row = {name: "Episodio " + value + (label ? " · " + label : ""), url: watch + value};
      if (Number.isInteger(number) && number > 0) row.episodeNumber = number;
      else row.episodeOrdinal = String(value);
      if (typeof thumbnail === "string" && /^https:\/\//.test(thumbnail)) row.thumbnail = thumbnail;
      rows.set(number, row);
    }
    try {
      const response = await this.get(page + "/__data.json", page);
      const table = response?.nodes?.find(node => node?.data?.[0]?.animeInfo != null)?.data;
      const info = table && table[table[0].animeInfo];
      if (!info) throw new Error("AnimeX no devolvió la ficha del anime.");
      name = table[info.titleEnglish] || table[info.titleRomaji] || table[info.title];
      evidence.altTitles = [table[info.titleRomaji], table[info.titleEnglish], table[info.titleNative]]
        .filter(t => typeof t === "string" && t !== name);
      evidence.status = table[info.status];
      evidence.format = table[info.format];
      evidence.year = table[info.seasonYear];
      evidence.malId = table[info.idMal];
      if (Number.isSafeInteger(table[info.episodes])) evidence.episodeCount = table[info.episodes];
      const images = table[info.coverImage] || {};
      image = table[images.extraLarge] || table[images.large] || "";
      desc = String(table[info.description] || "").replace(/<[^>]+>/g, " ").trim();
      if (!name) throw new Error("Falta el título de AnimeX.");
      if (table[info.status] !== "NOT_YET_RELEASED") {
        const id = table[info.slug];
        if (!id) throw new Error("Falta el identificador de AnimeX.");
        const data = await this.get(episodeHost + "/rest/api/episodes?id=" + encodeURIComponent(id), page);
        const episodes = Array.isArray(data) ? data : data?.episodes ?? data?.results;
        if (!Array.isArray(episodes)) throw new Error("AnimeX no devolvió los episodios.");
        const audio = new Map();
        const available = flag => flag === true || flag === 1 || flag === "1";
        for (const episode of episodes) {
          const sub = available(episode?.hasSub), dub = available(episode?.hasDub);
          if (!sub && !dub) continue;
          add(episode.number, episode.titles?.en, episode.img);
          const n = Number(episode.number);
          const flags = audio.get(n) || {};
          audio.set(n, { sub: flags.sub || sub, dub: flags.dub || dub });
        }
        for (const [n, row] of rows) {
          const {sub, dub} = audio.get(n);
          row.name += " · " + (sub && dub ? "SUB / DUB" : sub ? "SUB" : "DUB");
        }
        if (!rows.size) throw new Error("No hay episodios disponibles en AnimeX.");
      }
    } catch (error) {
      // Server-rendered episode links are independent of the indexed JSON
      // table and of the secondary episode API. Never infer a list from totals.
      let html;
      try { html = await this.get(page); } catch (_) { throw error; }
      if (typeof html !== "string") throw error;
      const heading = html.match(/<h1\b[^>]*>([\s\S]*?)<\/h1>/i)?.[1];
      name ||= heading?.replace(/<[^>]+>/g, "").trim();
      for (const [, path, number] of html.matchAll(/<a\b[^>]*\shref=["'](?:https:\/\/animex\.one)?\/watch\/([a-z0-9-]+)-episode-(\d+(?:\.\d+)?)\/?["']/gi)) {
        if (path === route[2]) add(number);
      }
      if (!name || !rows.size) throw error;
    }
    const urls = [...rows].sort((a,b) => a[0] - b[0]).map(entry => entry[1]);
    return {
      title: name, cover: image || "", desc: desc || "", ...evidence,
      episodes: urls.length ? [{title: "Episodios", urls}] : [],
    };
  }

  async watch(url) {
    const selected=await eriSelected(this,url,base+"/");
    if (selected) return selected;
    if (!/^https:\/\/animex\.one\/watch\/[a-z0-9-]+-episode-\d+(?:\.\d+)?\/?$/i.test(url)) {
      throw new Error("Enlace de episodio de AnimeX no válido.");
    }
    try {
      const html=await this.get(url);
      const direct=eriLiteral(String(html).replace(/<script\b[^>]*>[\s\S]*?<\/script>/gi,""),url);
      if (direct) return direct;
      const frames=Array.from(String(html).matchAll(/<iframe\b[^>]*>/gi),([tag])=>({
        url:eriAttr(tag,"data-src") || eriAttr(tag,"src")
      })).filter(row=>eriOrder(row.url)<5 && publicServer(row.url));
      const episode=Number(url.match(/-episode-([\d.]+)/)?.[1]);
      for(const [,number,player] of String(html).matchAll(/\bepisode:([\d.]+),player_url:"(https:\/\/flixcloud\.cc\/e\/[^"]+)"/g)) {
        if (Number(number)===episode) frames.push({name:"FlixCloud",url:player});
      }
      const result=await eriPick(this,url,frames);
      if (result) return result;
    } catch (_) {}
    return { type: "browser", url, headers: {} };
  }
}

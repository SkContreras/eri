// ==JiruHubExtension==
// @name         AnimeYT
// @package       animeyt.cc
// @version       v0.2.5
// @author       サメeri
// @lang         es
// @type         bangumi
// @license      MIT
// @webSite      https://animeyt.cc
// @icon          https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/animeyt.cc.png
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
// <eri:container>
// Generado desde tools/extensions/native/container.js
async function eriContainer(ctx,episode,frame) {
  const host=eriHost(frame);
  if (!["mytsumi.com","animed23.online"].includes(host)) return null;
  let html=await eriPage(ctx,frame,episode);
  const play=html.match(/<a\b[^>]*\bid=["'](?:mytsumi|embed)-intro-play["'][^>]*>/i)?.[0];
  const next=eriAttr(play,"href");
  if (next && eriHost(next)===host && next!==frame) {
    html=await eriPage(ctx,next,frame);
    frame=next;
  }
  // Some episodes show a language selector before listing any players.
  // Only follow links actually offered by this container, once per language.
  const languages=new Map();
  for(const [tag] of html.matchAll(/<a\b[^>]*>/gi)){
    const link=eriAttr(tag,"href");
    const lang=link.match(/[?&]lang=(SUB|LAT|DUB|CAST)(?:&|$)/i)?.[1]?.toUpperCase();
    if (lang && eriHost(link)===host && link.split("?")[0]===frame.split("?")[0] &&
        link.startsWith(frame+"&") && !languages.has(lang)) languages.set(lang,link);
  }
  function players(text,prefix) {
    const options=[];
    for(const [tag] of text.matchAll(/<[^>]*\sdata-player-url=["'][^>]+>/gi)){
      const url=eriAttr(tag,"data-player-url");
      if (publicServer(url)) options.push({url,name:prefix+eriLabel(url)});
    }
    return options;
  }
  const primary=players(html,"");
  if (primary.length || !languages.size)
    return await eriPick(ctx,episode,primary,frame) || eriLiteral(html,frame);
  const groups=await Promise.all([...languages].map(async ([lang,link])=>{
    try {return {link,rows:players(await eriPage(ctx,link,frame),lang+" · ")};}
    catch (_) {return {link,rows:[]};}
  }));
  const first=groups[0];
  const result=await eriPick(ctx,episode,first.rows,first.link);
  if (!result) return null;
  for(const group of groups.slice(1)) {
    const counts=new Map();
    for(const {name,url} of group.rows.slice(0,12)) {
      const count=(counts.get(name)||0)+1;
      counts.set(name,count);
      result.serverChoices[name+(count>1?" "+count:"")]=url;
      ctx._eriPages.set(url,group.link);
    }
  }
  return result;
}
// </eri:container>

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
    await eriMarcar(this,urls,u=>this.get(u,url));
    return { title, cover, desc, episodes: urls.length ? [{ title: "Episodios", urls }] : [] };
  }

  async watch(url) {
    const selected=await eriSelected(this,url,base+"/");
    if (selected) return selected;
    const address = siteUrl(url);
    if (!address) throw new Error("El enlace no pertenece a AnimeYT.");
    try {
      const html = await this.get(address);
      (this.eriIdiomas ||= new Map()).set(address,eriIdioma(html));
      const direct=eriLiteral(html,address);
      if (direct) return direct;
      const frame=html.match(/<iframe\b[^>]*\s(?:data-)?src=["'](https:\/\/mytsumi\.com\/[^"']+)["']/i)?.[1];
      if (frame) {
        const result=await eriContainer(this,address,eriClean(frame));
        if (result) return result;
      }
    } catch (_) {}
    return { type: "browser", url: address, headers: {} };
  }
}

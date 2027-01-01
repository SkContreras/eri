// ==JiruHubExtension==
// @name Kotomare
// @package       kotomare.com
// @version       v1.0.5
// @author       サメeri
// @lang es
// @type bangumi
// @license MIT
// @webSite https://kotomare.com
// @discoverFilters true
// @description Lector independiente de Kotomare para Eri. Selección de audio y reproducción local cuando está disponible.
// @icon          https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/kotomare.com.png
// ==/JiruHubExtension==
// Autoría original: OpenAI Codex y ERI

// La licencia cubre el lector. Los contenidos y los reproductores pertenecen a sus titulares.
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

  _cache = new Map()
  _pending = new Map()

  // Novedades y la búsqueda vacía comparten la misma página en curso.
  async _remember(key, read) {
    const cached = this._cache.get(key)
    if (cached && cached.until > Date.now()) return cached.value
    if (this._pending.has(key)) return this._pending.get(key)
    const pending = Promise.resolve().then(read)
    this._pending.set(key, pending)
    try {
      const value = await pending
      this._cache.delete(key)
      if (this._cache.size >= 8) this._cache.delete(this._cache.keys().next().value)
      this._cache.set(key, { value, until: Date.now() + 60000 })
      return value
    } finally {
      this._pending.delete(key)
    }
  }

  async _get(path, timeoutMs = 10500) {
    const data = await this.request(path, {
      headers: { "Miru-Url": "https://api.kotomare.com/api", Accept: "application/json" },
      timeoutMs
    })
    if (!data || typeof data !== "object" || Array.isArray(data) || data.error)
      throw Error("Kotomare no ha devuelto datos válidos. Vuelve a intentarlo.")
    return data
  }

  _text(s) {
    return typeof s === "string" ? s.replace(/<br\s*\/?>/gi, "\n")
      .replace(/<[^>]*>/g, "").replace(/&amp;/g, "&").replace(/&quot;/g, '"')
      .replace(/&#0?39;|&apos;/g, "'").replace(/&nbsp;/g, " ").trim() : ""
  }

  _image(s) {
    if (typeof s === "string" &&
        /^https:\/\/(?:s\d+\.anilist\.co|img\d+\.ak\.crunchyroll\.com)\/[^\s\\?#]+$/i.test(s))
      return s
  }

  _id(url) {
    const match = /^https:\/\/kotomare\.com\/anime\/([1-9]\d{0,8})(?:\/[a-z0-9-]+)?\/?$/.exec(url)
    if (!match) throw Error("Ficha de Kotomare inválida")
    return Number(match[1])
  }

  _card(anime) {
    const id = anime?.anilist_id ?? anime?.id
    const title = this._text(anime?.title) || this._text(anime?.titles?.romaji)
    if (!title || !Number.isInteger(id) || id < 1 || id > 999999999 ||
        anime.metadata?.is_adult || anime.is_adult) return null
    return {
      title, url: "https://kotomare.com/anime/" + id, anilistId: id,
      cover: this._image(anime.cover_image) || this._image(anime.images?.cover_large),
      releaseDate: anime.metadata?.start_date || anime.season_year,
      episodeCount: anime.episodes_count, popularity: anime.popularity,
      tags: Array.isArray(anime.genres) ? anime.genres : []
    }
  }

  _cards(rows, exclude) {
    const result = [], ids = new Set([exclude])
    for (const row of rows) {
      const card = this._card(row)
      if (!card || ids.has(card.anilistId)) continue
      ids.add(card.anilistId)
      result.push(card)
    }
    return result
  }

  async createFilter() {
    const field = (title, options) => ({
      title, min: 0, max: 1, default: "any", options: { any: "Todos", ...options }
    })
    const years = {}
    for (let year = new Date().getFullYear() + 1; year >= 1941; year--) years[year] = String(year)
    return {
      genre: field("Género", {
        Action: "Acción", Adventure: "Aventura", Comedy: "Comedia", Drama: "Drama",
        Fantasy: "Fantasía", Horror: "Terror", "Mahou Shoujo": "Mahou Shoujo",
        Mecha: "Mecha", Music: "Música", Mystery: "Misterio", Psychological: "Psicológico",
        Romance: "Romance", "Sci-Fi": "Ciencia ficción", "Slice of Life": "Vida cotidiana",
        Sports: "Deportes", Supernatural: "Sobrenatural", Thriller: "Suspense"
      }),
      year: field("Año", years),
      format: field("Formato", {
        TV: "Serie TV", TV_SHORT: "Serie corta", MOVIE: "Película",
        SPECIAL: "Especial", OVA: "OVA", ONA: "ONA", MUSIC: "Vídeo musical"
      }),
      status: field("Estado", {
        RELEASING: "En emisión", FINISHED: "Finalizado", NOT_YET_RELEASED: "Próximamente",
        HIATUS: "En pausa", CANCELLED: "Cancelado"
      }),
      sort: { title: "Orden", min: 0, max: 1, default: "POPULARITY_DESC", options: {
        POPULARITY_DESC: "Popularidad", TRENDING_DESC: "Tendencias", SCORE_DESC: "Puntuación",
        START_DATE_DESC: "Más recientes", TITLE_ROMAJI: "Título A-Z"
      } }
    }
  }

  async latest(page) {
    return this.search("", page)
  }

  async search(query, page, filter) {
    page = Number(page ?? 1)
    if (!Number.isSafeInteger(page) || page < 1) return []
    const parts = [], text = String(query ?? "").trim()
    const add = (key, value) => parts.push(key + "=" + encodeURIComponent(value).replace(/%20/g, "+"))
    if (text) add("q", text)
    const fields = await this.createFilter()
    for (const key of ["genre", "year", "format", "status", "sort"]) {
      const field = fields[key]
      const selected = filter?.[key]?.[0]
      const value = typeof selected === "string" && Object.prototype.hasOwnProperty.call(field.options, selected)
        ? selected : field.default
      if (value !== "any") add(key === "genre" ? "genres" : key, value)
    }
    const path = "/anilist/browse?" + parts.join("&") + "&page=" + page + "&limit=24"
    return this._remember(path, async () => {
      const started = Date.now()
      let data
      try {
        data = await this._get(path)
      } catch (error) {
        // Una sola repetición de la consulta de catálogo dentro del plazo
        // de Descubrir. Respeta cancelaciones, bloqueos y límites de la API.
        const reason = String(error)
        const remaining = 13500 - (Date.now() - started)
        // Sameeri signals its HTTP deadline with CancelToken("Request timed out").
        const cancelled = /cancelled|canceled/i.test(reason) && !/request timed out/i.test(reason)
        if (remaining < 1000 || cancelled || /\b(?:401|403|429)\b/i.test(reason) ||
            !/\b(?:502|503|504)\b|timed out|timeout|connection reset/i.test(reason)) throw error
        data = await this._get(path, Math.min(remaining, 10500))
      }
      if (!Array.isArray(data.animes)) throw Error("No se pudo leer el catálogo de Kotomare")
      if (Number(data.page ?? 1) !== page) return []
      return this._cards(data.animes)
    })
  }

  // La web identifica cada temporada por su propio ID. El contador puede incluir estrenos futuros.
  async _numbers(id) {
    return this._remember("ep:" + id, async () => {
      const data = await this._get("/scrape/animeav1/from-anilist/" + id + "/episodes")
      if (!Array.isArray(data.episodes)) throw Error("No se pudo leer la lista de episodios")
      const numbers = new Set()
      for (const row of data.episodes) {
        const n = row?.number
        if (typeof n === "number" && /^\d{1,6}(?:\.\d{1,3})?$/.test(String(n))) numbers.add(n)
      }
      return [...numbers].sort((a, b) => a - b)
    })
  }

  _episodeInfo(rows) {
    const info = new Map()
    for (const row of Array.isArray(rows) ? rows : []) {
      const match = /^(?:Episode|Episodio|Ep\.?)\s+(\d+(?:\.\d+)?)\s*[-:–—]\s*(.+)$/i.exec(this._text(row?.title))
      if (!match) continue
      const n = Number(match[1])
      if (!info.has(n)) info.set(n, { title: match[2], thumbnail: this._image(row.thumbnail) })
    }
    return info
  }

  async detail(url) {
    const id = this._id(url)
    return this._remember("detail:" + id, async () => {
      const [data, numbers] = await Promise.all([
        this._get("/anilist/anime/" + id + "/full"), this._numbers(id)
      ])
      const a = data.anime, card = this._card(a)
      if (!card || card.anilistId !== id) throw Error("Ficha de Kotomare no disponible")
      const info = this._episodeInfo(a.streaming_episodes)
      const movie = a.format === "MOVIE" && numbers.length === 1
      const urls = numbers.map(n => ({
        name: movie ? "Película" : "Episodio " + n,
        episodeNumber: Number.isInteger(n) && n > 0 ? n : undefined,
        episodeOrdinal: String(n), url: card.url + "/ep/" + n,
        ...info.get(n)
      }))
      const names = a.titles || {}
      const relations = Array.isArray(a.relations) ? a.relations : []
      const related = relations.filter(r => r?.type === "ANIME")
      const rank = r => ["SEQUEL", "PREQUEL"].includes(r.relation_type) ? 0 : 1
      related.sort((a, b) => rank(a) - rank(b))
      return {
        ...card, desc: this._text(a.synopsis), backdrop: this._image(a.banner_image),
        altTitles: [...new Set([names.romaji, names.english, names.native,
          ...(Array.isArray(names.synonyms) ? names.synonyms : [])
        ].map(s => this._text(s)).filter(s => s && s !== card.title))],
        year: a.season_year, malId: a.mal_id, format: a.format, status: a.status,
        related: this._cards(related, id),
        episodes: urls.length ? [{ title: card.title, urls }] : []
      }
    })
  }

  async checkUpdate(url) {
    const numbers = await this._numbers(this._id(url))
    return numbers.length ? "Episodio " + numbers[numbers.length - 1] : ""
  }

  // El reproductor del sitio ofrece el idioma y el servidor. No se guardan enlaces temporales.
  async watch(url) {
    const selected=await eriSelected(this,url,"https://kotomare.com/");
    if (selected) return selected;
    const choice=typeof url==="string" && url.match(/#eri-audio=(SUB|DUB|LAT|CAST)$/)
    if(choice) url=url.slice(0,-choice[0].length)
    if (typeof url !== "string" || !/^https:\/\/kotomare\.com\/anime\/[1-9]\d{0,8}\/ep\/\d{1,6}(?:\.\d{1,3})?$/.test(url))
      throw Error("Enlace de episodio inválido")
    try {
      const [,id,n]=url.match(/\/anime\/(\d+)\/ep\/([\d.]+)$/)
      const data=await this._get("/scrape/animeav1/from-anilist/"+id+"/episodes")
      const page=data.episodes.find(e=>String(e.number)===n)?.url
      if (/^https:\/\/animeav1\.com\/media\/[a-z0-9-]+\/[\d.]+$/i.test(page) && page.endsWith("/"+n)) {
        const response=await this.request("",{timeoutMs:5500,headers:{"Miru-Url":page+"/__data.json",Referer:page}})
        const t=response.nodes.at(-1).data, refs=t[t[0].embeds], embeds={}
        for (const [key,ref] of Object.entries(refs)) {
          if (!["SUB","DUB","LAT","CAST"].includes(key)) continue;
          embeds[key]=t[ref].map(i=>({url:t[t[i].url],name:t[t[i].server]})).filter(o=>publicServer(o.url));
        }
        const langs=Object.keys(embeds).filter(key=>embeds[key].length);
        const lang=choice?.[1] || (langs.includes("SUB")?"SUB":langs[0]);
        if (!lang || !embeds[lang]?.length) return {type:"browser",url};
        const options=embeds[lang].map(o=>({...o,name:lang+" · "+(o.name || eriLabel(o.url))}));
        const media=await eriPick(this,url,options,page);
        if (media) {
          for(const other of langs) if(other!==lang) {
            for(const o of embeds[other]) {
              if (this._eriPages.size>=160) this._eriPages.delete(this._eriPages.keys().next().value);
              this._eriPages.set(o.url,page);
              media.serverChoices[other+" · "+(o.name||eriLabel(o.url))]=o.url;
            }
          }
          return {...media,downloadAllowed:false};
        }
      }
    } catch (_) {}
    return { type: "browser", url, headers: {}, downloadAllowed: false }
  }
}

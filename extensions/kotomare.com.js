// ==JiruHubExtension==
// @name Kotomare
// @package       kotomare.com
// @version       v1.0.3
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
async function eriAvMedia(ctx, page, embeds) {
  const items = Object.values(embeds || {}).flat();
  for (const {url} of items) {
    if (!/^https:\/\/(?:www\.)?mp4upload\.com\/embed-[a-z0-9]+\.html$/i.test(url)) continue;
    try {
      const body = await ctx.request("",{timeoutMs:5500,headers:{"Miru-Url":url,Referer:page}});
      const m=String(body).match(/<(?:video|source)\b[^>]*?\ssrc=["'](https:\/\/[a-z0-9.-]+\.mp4upload\.com(?::\d+)?\/[^"'<>\s?#]+\.mp4(?:\?[^"'<>\s]*)?)["']/i);
      if(m) return {type:"mp4",url:m[1].replace(/&amp;/g,"&"),headers:{Referer:url},downloadAllowed:false};
    } catch (_) {}
  }
}


export default class extends Extension {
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
        for(const [k,v] of Object.entries(refs)) embeds[k]=t[v].map(i=>({url:t[t[i].url]}))
        const options={}
        for(const k of ["SUB","DUB","LAT","CAST"]) if (embeds[k]?.some(row=>/^https:\/\/(?:www\.)?mp4upload\.com\/embed-/i.test(row.url))) options[k+" · MP4Upload"]=url+"#eri-audio="+k
        const k=choice?choice[1]:Object.keys(options)[0]?.split(" ")[0]
        const media=k && await eriAvMedia(this,page,{[k]:embeds[k]||[]})
        if(media) return {...media,serverChoices:options,headers:{...media.headers,"X-Primary-Server":k+" · MP4Upload"}}
      }
    } catch (_) {}
    return { type: "browser", url, headers: {}, downloadAllowed: false }
  }
}

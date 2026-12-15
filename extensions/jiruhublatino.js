// ==MiruExtension==
// @name         JiruHub Latino
// @version      v0.3.10
// @discoverFilters true
// @author       jephMD
// @lang         es
// @license      MIT
// @icon         https://raw.githubusercontent.com/jephersonRD/JiruHub/main/icons/app.png
// @package      jiruhublatino
// @type         bangumi
// @webSite      https://www.1024terabox.com
// @nsfw         false
// ==/MiruExtension==

const API_URL = "https://raw.githubusercontent.com/jephersonRD/JiruHub/main/extensions/anime_db.json";
const PAGE_SIZE = 20;

function sha1_raw(bytes) {
  var h = [0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476, 0xc3d2e1f0];
  var ml = bytes.length * 8;
  var p = bytes.slice();
  p.push(0x80);
  while ((p.length * 8) % 512 !== 448) p.push(0);
  p.push(0, 0, 0, 0);
  p.push((ml >>> 24) & 0xff, (ml >>> 16) & 0xff, (ml >>> 8) & 0xff, ml & 0xff);
  var w = new Array(80);
  for (var bi = 0; bi < p.length; bi += 64) {
    for (var i = 0; i < 16; i++) w[i] = ((p[bi + i * 4] << 24) | (p[bi + i * 4 + 1] << 16) | (p[bi + i * 4 + 2] << 8) | p[bi + i * 4 + 3]) >>> 0;
    for (var i = 16; i < 80; i++) w[i] = ((w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16]) << 1 | (w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16]) >>> 31) >>> 0;
    var a = h[0], B = h[1], c = h[2], d = h[3], e = h[4];
    for (var i = 0; i < 80; i++) {
      var f, k;
      if (i < 20) { f = (B & c) | ((~B) & d); k = 0x5a827999; }
      else if (i < 40) { f = B ^ c ^ d; k = 0x6ed9eba1; }
      else if (i < 60) { f = (B & c) | (B & d) | (c & d); k = 0x8f1bbcdc; }
      else { f = B ^ c ^ d; k = 0xca62c1d6; }
      var temp = ((a << 5) | (a >>> 27)) + f + e + k + (w[i] >>> 0) >>> 0;
      e = d; d = c; c = ((B << 30) | (B >>> 2)) >>> 0; B = a; a = temp;
    }
    h[0] = (h[0] + a) >>> 0; h[1] = (h[1] + B) >>> 0; h[2] = (h[2] + c) >>> 0; h[3] = (h[3] + d) >>> 0; h[4] = (h[4] + e) >>> 0;
  }
  var out = [];
  for (var i = 0; i < 5; i++) { out.push((h[i] >>> 24) & 0xff, (h[i] >>> 16) & 0xff, (h[i] >>> 8) & 0xff, h[i] & 0xff); }
  return out;
}

function hmacSha1Hex(key, msg) {
  var kb = [];
  for (var i = 0; i < key.length; i++) kb.push(key.charCodeAt(i) & 0xff);
  if (kb.length > 64) kb = sha1_raw(kb);
  while (kb.length < 64) kb.push(0);
  var ipad = kb.map(function(b) { return b ^ 0x36; });
  var opad = kb.map(function(b) { return b ^ 0x5c; });
  var mb = [];
  for (var i = 0; i < msg.length; i++) mb.push(msg.charCodeAt(i) & 0xff);
  var inner = sha1_raw(ipad.concat(mb));
  var outer = sha1_raw(opad.concat(inner));
  var hex = "";
  for (var i = 0; i < outer.length; i++) hex += ("0" + outer[i].toString(16)).slice(-2);
  return hex;
}

function catalogGenres(anime) {
  return typeof anime.genres === "string" ? anime.genres.split(",").map(tag => tag.trim()).filter(Boolean) : [];
}
function catalogYear(anime) {
  const value = String(anime.releaseDate || anime.year || "");
  const match = /^(\d{4})(?:-\d{2}(?:-\d{2})?)?$/.exec(value);
  const year = match ? Number(match[1]) : 0;
  return year >= 1900 && year <= 2100 ? String(year) : null;
}
function nativeField(title, options) {
  return {title, min: 0, max: 1, default: "any", options: {any: "Todos", ...options}};
}
function catalogCard(anime) {
  return {
    title: anime.title,
    url: anime.id,
    cover: anime.cover,
    tags: catalogGenres(anime),
    releaseDate: anime.releaseDate || anime.year || null,
    popularity: Number.isInteger(anime.popularity) ? anime.popularity : null
  };
}

export default class extends Extension {
  constructor() {
    super();
    this.animeList = null;
    this.catalogAt = 0;
    this.catalogPending = null;
    this.catalogFailures = 0;
    this.catalogRetryAt = 0;
  }

  // Register the runtime even when the network is offline. The catalog
  // is loaded lazily on first use, not during extension initialization.
  async load() {}

  _now() { return Date.now(); }

  async _catalog() {
    const now = this._now();
    if (this.animeList !== null && now - this.catalogAt < 600000) return this.animeList;
    if (this.catalogPending) return this.catalogPending;
    if (now < this.catalogRetryAt) {
      if (this.animeList !== null) return this.animeList;
      throw Error("Catalog temporarily unavailable; retry shortly");
    }
    const pending = Promise.resolve().then(async () => {
      try {
        const raw = await this.request("", {headers: {"Miru-Url": API_URL}, timeoutMs: 8000});
        const data = typeof raw === "string" ? JSON.parse(raw) : raw;
        if (!data || !Array.isArray(data.animes)) throw Error("Invalid catalog response");
        const list = data.animes;
        const nagatoro = list.find(a => a.title === "Ijiranaide, Nagatoro-san");
        if (nagatoro && nagatoro.cover === "https://s4.anilist.co/file/anilistcdn/media/anime/cover/medium/bx132657-g5JvG13nLr6s.jpg") {
          nagatoro.cover = "https://cdn.myanimelist.net/images/anime/1900/110097.jpg";
        }
        this.animeList = list;
        this.catalogAt = this._now();
        this.catalogFailures = 0;
        this.catalogRetryAt = 0;
        return list;
      } catch (error) {
        this.catalogFailures++;
        this.catalogRetryAt = this._now() + Math.min(30000, 2000 * Math.pow(2, Math.min(4, this.catalogFailures - 1)));
        // Never write an empty array on failure. A previously successful
        // catalog is still useful while offline, without renewing its TTL.
        if (this.animeList !== null) return this.animeList;
        throw error;
      }
    });
    this.catalogPending = pending;
    try {
      return await pending;
    } finally {
      if (this.catalogPending === pending) this.catalogPending = null;
    }
  }

  async latest(page) {
    const list = await this._catalog();
    const p = Math.max(1, parseInt(page) || 1);
    const start = (p - 1) * PAGE_SIZE;
    return list.slice(start, start + PAGE_SIZE).map(catalogCard);
  }

  async createFilter() {
    const list = await this._catalog();
    const genres = [...new Set(list.flatMap(catalogGenres))].sort((a,b) => a.localeCompare(b));
    const years = [...new Set(list.map(catalogYear).filter(Boolean))].sort((a,b) => Number(b)-Number(a));
    return {
      genre: nativeField("Género", Object.fromEntries(genres.map(tag => ["tag:" + tag, tag]))),
      year: nativeField("Año", Object.fromEntries(years.map(year => [year, year])))
    };
  }

  async search(kw, page, filter) {
    const list = await this._catalog();
    const q = (kw || "").toLowerCase().trim();
    const genre = filter?.genre?.[0];
    const year = filter?.year?.[0];
    const filtered = list.filter(a => {
      const title = (a.title || "").toLowerCase();
      const genres = catalogGenres(a);
      const desc = (a.description || "").toLowerCase();
      if (q && !title.includes(q) && !genres.some(tag => tag.toLowerCase().includes(q)) && !desc.includes(q)) return false;
      if (genre && genre !== "any" &&
          (!genre.startsWith("tag:") || !genres.includes(genre.slice(4)))) return false;
      if (year && year !== "any" && catalogYear(a) !== year) return false;
      return true;
    });
    const p = Math.max(1, parseInt(page) || 1);
    const start = (p - 1) * PAGE_SIZE;
    return filtered.slice(start, start + PAGE_SIZE).map(catalogCard);
  }

  async detail(id) {
    const list = await this._catalog();
    const anime = list.find(a => a.id === id);
    if (!anime) return { title: "No encontrado", cover: "", desc: "", episodes: [] };
    const episodeRow = ep => {
      const row = { name: ep.name, url: ep.url };
      const ordinal = String(ep.name).trim().match(/^(?:(?:cap[ií]tulo|episodio|ep\.?)\s*)?0*(\d+)$/i);
      if (ordinal && Number.isSafeInteger(+ordinal[1]) && +ordinal[1] > 0) row.episodeNumber = +ordinal[1];
      return row;
    };
    let episodesOut = [];
    if (Array.isArray(anime.episodes)) {
      if (anime.episodes.length === 1 && anime.episodes[0].title === "Capitulos") {
        episodesOut = [{
          title: "Capitulos",
          urls: anime.episodes[0].urls.map(episodeRow)
        }];
      } else {
        episodesOut = anime.episodes.map(season => ({
          title: season.title,
          urls: season.urls.map(episodeRow)
        }));
      }
    }
    return { title: anime.title, cover: anime.cover, desc: anime.description || "", episodes: episodesOut,
      releaseDate: anime.releaseDate || anime.year || null, altTitles: anime.altTitles || anime.synonyms || [],
      format: anime.format, status: anime.status, anilistId: anime.anilistId, malId: anime.malId,
      episodeCount: anime.episodeCount };
  }

  async _getTeraboxCreds() {
    const cookieStr = await this.getCookie("browserid") || "";
    const match = cookieStr.match(/(?:^|;\s*)browserid=([^;]+)/);
    return { cookieStr, browserid: match ? match[1].trim() : "" };
  }

  async watch(url) {
    // URL directa de MP4 — reproducir sin procesamiento extra
    if (url.endsWith(".mp4")) {
      return {
        type: "mp4",
        url: url,
        headers: {
          "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120.0.0.0 Safari/537.36",
          "Referer": "https://www.1024terabox.com/",
          "Origin": "https://www.1024terabox.com"
        },
        subtitles: []
      };
    }

    const surlMatch = url.match(/\/s\/([a-zA-Z0-9_-]+)/);
    const surl = surlMatch ? surlMatch[1] : null;

    if (surl) {
      try {
        const { cookieStr, browserid } = await this._getTeraboxCreds();

        // Paso 1: Metadata del archivo via API de Terabox
        const infoUrl = "/api/shorturlinfo?shorturl=" + surl + "&root=1&app_id=250528&web=1&channel=dubox&clienttype=0";
        const infoRaw = await this.request(infoUrl, {
          headers: {
            "Cookie": cookieStr,
            "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120.0.0.0 Safari/537.36",
            "Referer": "https://www.1024terabox.com/",
            "Origin": "https://www.1024terabox.com"
          }
        });
        const infoData = typeof infoRaw === "string" ? JSON.parse(infoRaw) : infoRaw;

        if (infoData && infoData.errno === 0 && Array.isArray(infoData.list) && infoData.list.length > 0) {
          const file    = infoData.list[0];
          const fsId    = file.fs_id;
          const shareid = infoData.shareid;
          const uk      = infoData.uk;

          console.log("[Terabox] Archivo: " + file.server_filename + " | shareid=" + shareid + " uk=" + uk);

          // Paso 2: Generar firma HMAC-SHA1
          const ts        = Math.floor(Date.now() / 1000);
          const signInput = "0dubox" + browserid + ts;
          const hmacKey   = "iuuPc64E4Fhn0rTXEzrnbLph0o5qyEEa";
          const sign      = hmacSha1Hex(hmacKey, signInput);

          // Paso 3: Construir URL de streaming HLS
          const streamUrl = "https://www.1024terabox.com/share/streaming"
            + "?uk="         + uk
            + "&shareid="    + shareid
            + "&type=M3U8_FLV_264_360"
            + "&fid="        + fsId
            + "&sign="       + sign
            + "&timestamp="  + ts
            + "&esl=1&isplayer=1&ehps=1&clienttype=0&app_id=250528&web=1&channel=dubox";

          console.log("[Terabox] URL de stream generada, sign=" + sign.substring(0, 10) + "...");

          return {
            type: "hls",
            url: streamUrl,
            headers: {
              "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120.0.0.0 Safari/537.36",
              "Referer":    "https://www.1024terabox.com/",
              "Origin":     "https://www.1024terabox.com",
              "Cookie":     cookieStr
            },
            subtitles: []
          };
        } else {
          const errno = infoData ? infoData.errno : "desconocido";
          console.log("[Terabox] API error errno=" + errno);
        }
      } catch (e) {
        console.log("[Terabox] Error: " + String(e));
      }
    }

    // Fallback: devolver URL tal cual original
    return {
      type: "mp4",
      url: url,
      headers: {
        "User-Agent": "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/120.0.0.0 Safari/537.36",
        "Referer":    "https://www.1024terabox.com/",
        "Origin":     "https://www.1024terabox.com"
      },
      subtitles: []
    };
  }
}

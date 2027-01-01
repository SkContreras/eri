// ==MiruExtension==
// @name         JiruHub Latino
// @version       v0.3.15
// @discoverFilters true
// @author       サメeri
// @lang         es
// @license      MIT
// @icon          https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/jiruhublatino.png
// @package       jiruhublatino
// @type         bangumi
// @webSite      https://www.1024terabox.com
// @nsfw         false
// ==/MiruExtension==
// Autoría original: jephMD

const API_URL = "https://raw.githubusercontent.com/SkContreras/eri/main/extensions/anime_db.json";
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
        this.catalogAt=this._now(); return this.animeList = [{"id": "zom-100", "title": "Zom 100: Zombie ni Naru Made ni Shitai 100 no Koto", "cover": "https://s4.anilist.co/file/anilistcdn/media/anime/cover/medium/bx159831-cJUNqCqzuApc.png", "description": "Despues de anos siendo un esclavo corporativo, Akira vive en un departamento lleno de basura, tiene un sueldo pesimo y ni siquiera puede confesarle su amor a su companera. Pero cuando un apocalipsis zombie arrasa su ciudad, le da el empujon que necesita para vivir para si mismo. Ahora Akira esta en una mision para completar las 100 cosas en su lista de deseos antes de... bueno, morir. (Fuente: VIZ Media)", "genres": "Action, Adventure, Comedy, Horror, Supernatural", "episodes": [{"title": "Capitulos", "urls": [{"name": "Capitulo 01", "url": "https://1024terabox.com/s/1YN9Dl6o2yrwr6c924FZDNg"}, {"name": "Capitulo 02", "url": "https://1024terabox.com/s/14r11B8q-yHMj9BkR3mQqug"}, {"name": "Capitulo 03", "url": "https://1024terabox.com/s/1ut5QfsdZkcJfyjBIS1JuCg"}, {"name": "Capitulo 04", "url": "https://1024terabox.com/s/1jo2jspDxsjrgIikpuk0eyA"}, {"name": "Capitulo 05", "url": "https://1024terabox.com/s/1TVj2iIsk060A5P0fq0PBbg"}, {"name": "Capitulo 06", "url": "https://1024terabox.com/s/1v6cGtitgfde_2r9pAgMRTQ"}, {"name": "Capitulo 07", "url": "https://1024terabox.com/s/1dpJbpo6Zo0WSNupDYG5Gxg"}, {"name": "Capitulo 08", "url": "https://1024terabox.com/s/1bg08Zq7-FAEwo9AotmmIGA"}, {"name": "Capitulo 09", "url": "https://1024terabox.com/s/1XzeclUcpPsxgFL2CFmsKMw"}, {"name": "Capitulo 10", "url": "https://1024terabox.com/s/10879Jf5A-3FTfJgS1tHkhA"}, {"name": "Capitulo 11", "url": "https://1024terabox.com/s/16JT94sKtSJLMbNcqV-reOA"}, {"name": "Capitulo 12", "url": "https://1024terabox.com/s/10FEiDOTjiNvWEiKwhXqbtA"}]}]}, {"id": "cyberpunk-edgerunners", "title": "Cyberpunk: Edgerunners", "cover": "https://s4.anilist.co/file/anilistcdn/media/anime/cover/medium/bx120377-ayZPoxiWt4Li.jpg", "description": "Una serie de anime original ambientada en el universo de Cyberpunk 2077. Cyberpunk: Edgerunners cuenta una historia independiente de 10 episodios sobre un chico callejero que intenta sobrevivir en una ciudad del futuro obsesionada con la tecnologia y las modificaciones corporales. Con todo por perder, elige seguir vivo convirtiendose en un edgerunner, un mercenario forajido tambien conocido como cyberpunk. (Fuente: CD PROJEKT RED)", "genres": "Action, Drama, Psychological, Sci-Fi", "episodes": [{"title": "Capitulos", "urls": [{"name": "Capitulo 01", "url": "https://1024terabox.com/s/11G9VP6nery0O8J5PiP_vUA"}, {"name": "Capitulo 02", "url": "https://1024terabox.com/s/1haNNGfZDxbkNzKxIe1vbpg"}, {"name": "Capitulo 03", "url": "https://1024terabox.com/s/1X5bUJCSUH3T8F3bMXh1Sew"}, {"name": "Capitulo 04", "url": "https://1024terabox.com/s/1ViV95G2WvKHrygWFvYO-qg"}, {"name": "Capitulo 05", "url": "https://1024terabox.com/s/1yLOqm1Lg49cOfgkR6es2lQ"}, {"name": "Capitulo 06", "url": "https://1024terabox.com/s/1s5iz_h4hHJbSfEa_DhcZPw"}, {"name": "Capitulo 07", "url": "https://1024terabox.com/s/1Tg8xYieKtDVmmYTw9V3Iaw"}, {"name": "Capitulo 08", "url": "https://1024terabox.com/s/1oG6YnZbovcQ_z3hyts4PqQ"}, {"name": "Capitulo 09", "url": "https://1024terabox.com/s/1BqEygyjkHoJKOEDG_-WPgA"}, {"name": "Capitulo 10", "url": "https://1024terabox.com/s/1g1lPF2aHRCSoVjaTP6Wqow"}]}]}, {"id": "tsuki-ga-michibiku-isekai-douchuu", "title": "Tsuki ga Michibiku Isekai Douchuu", "cover": "https://s4.anilist.co/file/anilistcdn/media/anime/cover/medium/bx125206-O2MsOWdW1lVi.jpg", "description": "Makoto Misumi era un adolescente comun que de repente fue invocado a otro mundo como heroe. Pero la diosa de este mundo lo llamo feo y le quito su estatus de heroe, enviandolo al fin del mundo. En los yermos se encuentra con dragones, aranas, orcos, enanos y muchas otras razas no humanas. Makoto demuestra talento en la magia y el combate, algo que no podia hacer en su mundo anterior. Una fantasia sobre un chico que fue abandonado por los dioses y la humanidad e intenta reiniciar su vida en este nuevo mundo. (Fuente: Crunchyroll)", "genres": "Action, Adventure, Comedy, Fantasy", "episodes": [{"title": "Temporada 1", "urls": [{"name": "Capitulo 01", "url": "https://1024terabox.com/s/1K7Mzb6X0tkC2oplX7ZnEEg"}, {"name": "Capitulo 02", "url": "https://1024terabox.com/s/1rtqh69nGt_nz1O70qxbkmQ"}, {"name": "Capitulo 03", "url": "https://1024terabox.com/s/1yRUHNQOQICu_ua3L1p7XVAE"}, {"name": "Capitulo 04", "url": "https://1024terabox.com/s/1mB8M98ZtIf2cz54qNCSiiw"}, {"name": "Capitulo 05", "url": "https://1024terabox.com/s/1cZ-cPhRWF6mCy1MHXhEQRQ"}, {"name": "Capitulo 06", "url": "https://1024terabox.com/s/1nJFFuM62SP1-m4FL4g4i6A"}, {"name": "Capitulo 07", "url": "https://1024terabox.com/s/1KKikMzy-N86tOi1LDHc7-A"}, {"name": "Capitulo 08", "url": "https://1024terabox.com/s/13x5_TaCZveZoxbesRwtkTQ"}, {"name": "Capitulo 09", "url": "https://1024terabox.com/s/1enpG3B1iNfrf8sDfLgw5kw"}, {"name": "Capitulo 10", "url": "https://1024terabox.com/s/1JSEpdUXpARSBV1FeKSSP_w"}, {"name": "Capitulo 11", "url": "https://1024terabox.com/s/197vQjhEO0ClaWbpemEt1Yg"}, {"name": "Capitulo 12", "url": "https://1024terabox.com/s/1p0dT1PYkaS9UD89Hc-zJRg"}]}, {"title": "Temporada 2", "urls": [{"name": "Capitulo 01", "url": "https://1024terabox.com/s/1Gd2jYnTbNWYM84NmnauC0w"}, {"name": "Capitulo 02", "url": "https://1024terabox.com/s/1cNNfKvd6ksnYFvVYCr5P0Q"}, {"name": "Capitulo 03", "url": "https://1024terabox.com/s/1yTu2JL7ZHFK3LPF-FUC48Q"}, {"name": "Capitulo 04", "url": "https://1024terabox.com/s/148M5DUYE67B7625DN4xPMw"}, {"name": "Capitulo 05", "url": "https://1024terabox.com/s/1igofH_opBquxcIVvncU-Vg"}, {"name": "Capitulo 06", "url": "https://1024terabox.com/s/110VxaPauAwgIrJpbNvvEBg"}, {"name": "Capitulo 07", "url": "https://1024terabox.com/s/1q4ruT8eK9Ukjz40bal9EvQ"}, {"name": "Capitulo 08", "url": "https://1024terabox.com/s/1R8gOGoO4bruZNXVF-aRiuw"}, {"name": "Capitulo 09", "url": "https://1024terabox.com/s/1hYEAfhjobyEwclhdEC6vRQ"}, {"name": "Capitulo 10", "url": "https://1024terabox.com/s/1U7rbJP08WbrJncoE1vNfXw"}, {"name": "Capitulo 11", "url": "https://1024terabox.com/s/1xBQjbUKkAnoh2hdIEFrlcQ"}, {"name": "Capitulo 12", "url": "https://1024terabox.com/s/17bOKuT-3oMrtWb8DCXvFZg"}, {"name": "Capitulo 13", "url": "https://1024terabox.com/s/1V0UczLWLYSiLrTf9PkkXig"}, {"name": "Capitulo 14", "url": "https://1024terabox.com/s/18g3I28-RnFW3PIaVz0zp9A"}, {"name": "Capitulo 15", "url": "https://1024terabox.com/s/1Lcv-Qo5E2PKylJxLIJk_Ug"}, {"name": "Capitulo 16", "url": "https://1024terabox.com/s/1Gwh7P8B8pIUUt7O2aGyUfA"}, {"name": "Capitulo 17", "url": "https://1024terabox.com/s/1JMDMRSl14cFZBYQQ_L67TA"}, {"name": "Capitulo 18", "url": "https://1024terabox.com/s/14jpeC7LJMQVGZLNh-4FEzQ"}, {"name": "Capitulo 19", "url": "https://1024terabox.com/s/1EDuGy_LETA_VAXUa42_5sw"}, {"name": "Capitulo 20", "url": "https://1024terabox.com/s/1owxNU5EhDArnMuA4_MZzmg"}, {"name": "Capitulo 21", "url": "https://1024terabox.com/s/1RKGhJIP4ePkWZA6TgM7IUw"}, {"name": "Capitulo 22", "url": "https://1024terabox.com/s/1mjaqSZzGE-qK4_1XXz1Qpg"}, {"name": "Capitulo 23", "url": "https://1024terabox.com/s/1K-7iUaUxCfGd_rEIsSUiEw"}, {"name": "Capitulo 24", "url": "https://1024terabox.com/s/1DNUWeXIeLgCYlrootdO-FQ"}, {"name": "Capitulo 25", "url": "https://1024terabox.com/s/1rNCaMEHwCjxwSL94XTG0fg"}]}]}];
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
    const direct=eriMedia(url,"https://www.1024terabox.com/");
    if (direct) return {...direct,headers:{...direct.headers,Origin:"https://www.1024terabox.com"},subtitles:[]};
    if (!publicServer(url)) throw Error("Enlace no admitido");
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

    return {type:"browser",url};
  }
}

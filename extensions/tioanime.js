// ==JiruHubExtension==
// @name         TioAnime
// @version       v0.2.11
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
const PRIORITY = [
  /voe/i, /yourupload/i, /mp4upload/i,
  /ok\.?ru/i,
  /filemoon|filemoon\.sx/i,
  /streamtape/i,

  /dood/i,
  /mixdrop/i,
  /hqq|netu/i,
];

function publicServer(url) {
  if (typeof url !== "string" || url.length > 8192 || /[\s\\<>"'\x00-\x1f\x7f]/.test(url)) return false;
  const host = /^https:\/\/((?:[a-z0-9-]+\.)+[a-z]{2,63})(?::443)?(?=\/|[?#]|$)/i.exec(url);
  return !!host && !/\.(?:localhost|local|internal|lan|home|arpa)$/i.test(host[1]);
}

function directType(url) {
  const path = url.split(/[?#]/, 1)[0];
  return /\.mp4$/i.test(path) ? "mp4" : /\.m3u8$/i.test(path) ? "hls" : "";
}

function webOnly(url) {
  return /^https:\/\/(?:[\w-]+\.)*mega\.(?:nz|co\.nz)(?:[/:?#]|$)/i.test(url);
}

function nativeResult(result) {
  if (!result || !["mp4", "hls"].includes(result.type)) return false;
  return publicServer(result.url) || (result.type === "mp4" &&
    result.downloadAllowed === false && yourUploadVideo(result.url));
}

function yourUploadVideo(url) {
  return typeof url === "string" && url.length <= 8192 &&
    !/[\s\\<>"'#\x00-\x1f\x7f]/.test(url) &&
    /^https:\/\/vidcache\.net:8161\/[^?]+\.mp4(?:\?.*)?$/i.test(url);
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

export default class extends Extension {
  async load() {
    this.registerSetting({
      title: "Dominio de TioAnime",
      key: "tioanime",
      type: "input",
      description: "Dominio base del sitio (cámbialo si cambian de dominio)",
      defaultValue: "https://tioanime.com",
    });
    this.registerSetting({
      title: "YourUpload nativo (escritorio)",
      key: "youruploadNative",
      type: "toggle",
      description: "Permite MP4 de vidcache.net por el puerto 8161. Solo para la extensión del repositorio oficial en escritorio. Deja esta opción apagada en Microsoft Store o al importar un archivo.",
      defaultValue: "false",
    });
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

    const priority = ({ name, url }) => {
      if (webOnly(url)) return PRIORITY.length + 1;
      if (directType(url)) return -1;
      const rank = PRIORITY.findIndex(re => re.test(name) || re.test(this._origin(url)));
      return rank < 0 ? PRIORITY.length : rank;
    };
    servers.sort((a, b) => priority(a) - priority(b));
    this._serverNames = Object.fromEntries(servers.map(s => [s.url, s.name]));
    const serverChoices = Object.fromEntries(servers.map(s => [audio + s.name, s.url]));
    const referers = Object.fromEntries(servers.map(s => [audio + s.name, this._refererFor(s.url)]));
    const baseHeaders = {
      "X-Servers": JSON.stringify(serverChoices),
      "X-Server-Referers": JSON.stringify(referers),
    };

    for (const {name, url: embedUrl} of servers) {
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

    // Nada extraíble: devolvemos la lista para que se elija a mano.
    return {
      type: "browser",
      url: pageUrl,
      serverChoices,
      headers: { ...baseHeaders, "X-Primary-Server": audio + servers[0].name },
    };
  }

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

  async _extract(name, embedUrl) {
    if (webOnly(embedUrl)) return {type: "browser", url: embedUrl};
    const type = directType(embedUrl);
    if (type) return {type, url: embedUrl, headers: {Referer: await this._base() + "/"}};
    const n = String(name || "").toLowerCase();
    const u = this._origin(embedUrl);
    if (u.includes("voe") || n.includes("voe")) return this._watchVoe(embedUrl);
    if (u.includes("ok.ru") || u.includes("okru") || n.includes("okru")) return this._watchOkru(embedUrl);
    if (u.includes("filemoon") || n.includes("filemoon")) return this._watchFilemoon(embedUrl);
    if (u.includes("streamtape") || n.includes("streamtape")) return this._watchStreamtape(embedUrl);
    if (u.includes("yourupload") || n.includes("yourupload")) return this._watchYourUpload(embedUrl);
    if (u.includes("mp4upload") || n.includes("mp4upload")) return this._watchMp4Upload(embedUrl);
    if (u.includes("dood") || n.includes("dood")) return this._watchDood(embedUrl);
    if (u.includes("hqq") || u.includes("netu") || n.includes("netu") || n.includes("hqq"))
      return this._watchNetu(embedUrl);
    return this._watchGeneric(embedUrl, this._refererFor(embedUrl));
  }

  _fromHtml(html, referer) {
    if (!html || typeof html !== "string") return null;
    const hls =
      html.match(/["']([^"']+\.m3u8[^"']*)["']/i) ||
      html.match(/https?:\/\/[^"'\s<>]+\.m3u8[^"'\s<>]*/i);
    if (hls) {
      const url = hls[1] || hls[0];
      if (/^https?:\/\//i.test(url)) {
        return { type: "hls", url, headers: { "Referer": referer, "Origin": this._origin(referer) } };
      }
    }
    const mp4 =
      html.match(/["']([^"']+\.mp4(?:\?[^"']*)?(?=["']))["']/i) ||
      html.match(/https?:\/\/[^"'\s<>]+\.mp4[^"'\s<>]*/i);
    if (mp4) {
      const url = mp4[1] || mp4[0];
      if (/^https?:\/\//i.test(url)) {
        return { type: "mp4", url, headers: { "Referer": referer, "Origin": this._origin(referer) } };
      }
    }
    return null;
  }

  _origin(url) {
    const origin = String(url).match(/^https?:\/\/[^/?#]+/i);
    return origin ? origin[0].toLowerCase() + "/" : "";
  }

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

  async _watchOkru(embedUrl) {
    const html = await this._get(embedUrl, "https://ok.ru/");
    if (!html) return this._err("okru");
    const hls =
      html.match(/hlsMasterPlaylistUrl\\?"\s*:\s*\\?"([^"\\]+)/i) ||
      html.match(/hlsMasterPlaylistUrl"\s*:\s*"([^"]+)/i);
    if (hls && hls[1]) {
      const url = hls[1].replace(/\\\//g, "/");
      return { type: "hls", url, headers: { "Referer": embedUrl, "Origin": "https://ok.ru/" } };
    }
    const mp4 =
      html.match(/\\?"url\\?"\s*:\s*\\?"(https:[^"\\]+\.mp4[^"\\]*)/i) ||
      html.match(/"url"\s*:\s*"(https:[^"]+\.mp4[^"]*)"/i);
    if (mp4 && mp4[1]) {
      const url = mp4[1].replace(/\\\//g, "/");
      return { type: "mp4", url, headers: { "Referer": embedUrl, "Origin": "https://ok.ru/" } };
    }
    return this._err("okru");
  }

  async _watchFilemoon(embedUrl) {
    const html = await this._get(embedUrl, this._refererFor(embedUrl));
    const m =
      (html && html.match(/file\s*:\s*["']([^"']+)["']/i)) ||
      (html && html.match(/sources\s*:\s*\[\s*\{\s*file\s*:\s*["']([^"']+)["']/i));
    if (!m || !m[1]) return this._err("filemoon");
    const url = m[1].replace(/\\\//g, "/");
    return {
      type: /\.m3u8/i.test(url) ? "hls" : "mp4",
      url,
      headers: { "Referer": embedUrl, "Origin": this._origin(embedUrl) },
    };
  }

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

  async _watchYourUpload(embedUrl) {
    const html = await this._get(embedUrl, "https://www.yourupload.com/");
    if (!html) return this._err("yourupload");
    const m =
      (html.match(/file\s*:\s*["']?(https?:\/\/[^'"<>\s]+\.mp4(?:\?[^'"<>\s]*)?(?=["']))/i) ||
      (html.match(/["'](https?:\/\/[^"'<>\s]+\.mp4[^"'<>\s]*)/i)));
    const url = m && (m[1] || m[0]);
    if (!url) return this._err("yourupload");
    const alternate = yourUploadVideo(url);
    if (alternate && (!/^https:\/\/(?:www\.)?yourupload\.com\//i.test(embedUrl) ||
        String(await this.getSetting("youruploadNative")) !== "true")) {
      return { type: "browser", url: embedUrl };
    }
    return {
      ...(alternate ? {downloadAllowed: false} : {}),
      type: "mp4",
      url,
      headers: { "Referer": embedUrl, "Origin": "https://www.yourupload.com/" },
    };
  }

  async _watchMp4Upload(embedUrl) {
    const html = await this._get(embedUrl, "https://www.mp4upload.com/");
    if (!html) return this._err("mp4upload");
    const m =
      (html.match(/src\s*:\s*["'](https?:\/\/[^"']+\.mp4(?:\?[^"']*)?(?=["']))/i) ||
      (html.match(/["'](https?:\/\/[^"']+\.mp4(?:\?[^"']*)?(?=["']))/i)));
    const url = m && (m[1] || m[0]);
    if (!url) return this._err("mp4upload");
    return {
      type: "mp4",
      url,
      headers: { "Referer": embedUrl, "Origin": "https://www.mp4upload.com/" },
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

  async _watchGeneric(embedUrl, referer) {
    const html = await this._get(embedUrl, referer);
    if (!html) return this._err("generic");
    const direct = this._fromHtml(html, embedUrl);
    if (direct) return direct;
    // Un nivel de iframe anidado.
    const iframe =
      (html.match(/<iframe[^>]+src=["']([^"']+)["']/i) || [])[1] ||
      (html.match(/<embed[^>]+src=["']([^"']+)["']/i) || [])[1];
    if (iframe) {
      const next = this._abs(iframe, this._origin(embedUrl));
      if (next && next !== embedUrl) {
        const inner = await this._get(next, embedUrl);
        const found = this._fromHtml(inner, next);
        if (found) return found;
      }
    }
    return this._err("generic");
  }
}

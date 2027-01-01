// ==JiruHubExtension==
// @name         Otakuria · Shade y LeerCapítulo
// @version v0.1.1
// @author       サメeri
// @lang         es
// @license      MIT
// @icon https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/otakuria.com.png
// @package      otakuria.com
// @type         manga
// @webSite      https://otakuria.com
// ==/JiruHubExtension==

export default class extends Extension {
  async latest(page) { return this.search("", page); }

  // Adaptadores propios de dos fuentes identificadas en el directorio de Otakuria.
  get(source, path) {
    const origin = source === "shade" ? "https://shademanga.com" : "https://www.leercapitulo.co";
    return this.request(path, {headers: {"Miru-Url": origin, Referer: origin + "/"}});
  }

  async search(keyword, page = 1) {
    const q = encodeURIComponent(keyword);
    const results = await Promise.allSettled([
      this.get("shade", keyword ? "/api/series-locales/search-candidates?q=" + q + "&includeAdult=false&take=120" :
        "/api/series-locales/capitulos/recientes?page=" + page + "&pageSize=24"),
      this.get("leer", "/manga/?q=" + q + "&page=" + page)
    ]);
    const rows = new Map();
    const shade = results[0].value;
    const series = keyword ? (Array.isArray(shade) ? shade.slice((page-1)*24,page*24) : []) :
      (shade?.items || []).map(i => i.serie);
    for (const s of series) {
      if (!s || !s.publicId || s.esMayorDeEdad !== false) continue;
      const url = "shade:" + s.publicId;
      rows.set(url, {title: s.titulo + " · Shade", cover: s.portadaUrl, url});
    }
    const html = results[1].value || "";
    for (const card of html.split('<article class="lc-card">').slice(1)) {
      const path = card.match(/href="(\/manga\/[^"]+)"/)?.[1];
      const cover = card.match(/<img[^>]*src="(\/covers\/[^"]+)"/)?.[1];
      const name = card.match(/class="lc-card-name[^"]*"[^>]*>([^<]+)/)?.[1];
      if (path && cover && name) rows.set(path, {title: name.trim() + " · LeerCapítulo",
        url: "leer:" + path, cover: "https://www.leercapitulo.co" + cover});
    }
    if (results.every(r => r.status === "rejected")) throw Error("No se pudo acceder a las fuentes");
    return Array.from(rows.values());
  }

  async detail(id) {
    if (id.startsWith("shade:")) {
      const book = await this.get("shade", "/api/series-locales/" + encodeURIComponent(id.slice(6)));
      if (book.esMayorDeEdad) throw Error("Título restringido");
      const urls = book.capitulos.filter(c => c.visible !== false)
        .sort((a,b) => a.numeroCapitulo - b.numeroCapitulo)
        .map(c => ({name: c.titulo || "Capítulo " + c.numeroCapitulo, url: "shade:" + book.id + "/capitulos/" + c.id}));
      return {title: book.titulo, cover: book.portadaUrl, desc: book.descripcion,
        format: "ShadeManga", episodes: [{title: "es", urls}]};
    }
    const html = await this.get("leer", id.slice(5));
    const path = id.slice(5).replace("/manga/", "/leer/");
    const chapters = new Map();
    for (const m of html.matchAll(/href="(\/leer\/[^"]+\/([^"/]+)\/)"/g)) {
      if (m[1].startsWith(path)) chapters.set(m[1], {name: "Capítulo " + m[2], url: "leer:" + m[1]});
    }
    return {title: html.match(/<h1[^>]*>([\s\S]*?)<\/h1>/)[1].replace(/<[^>]+>/g,"").trim(),
      cover: "https://www.leercapitulo.co" + html.match(/src="(\/covers\/[^"]+)"/)[1],
      format: "LeerCapítulo", episodes: [{title: "es", urls: Array.from(chapters.values()).reverse()}]};
  }

  async watch(id) {
    if (id.startsWith("shade:")) {
      const chapter = await this.get("shade", "/api/series-locales/" + id.slice(6) + "/paginas");
      return {urls: chapter.paginas, headers: {Referer: "https://shademanga.com/"}};
    }
    const html = await this.get("leer", id.slice(5));
    const images = (html.match(/<img\b[^>]*data-index="\d+"[^>]*>/g) || []);
    if (!images.length) throw Error("LeerCapítulo no tiene páginas disponibles para este capítulo");
    return {urls: images.map(img => img.match(/(?:data-)?src="(https:\/\/[^"]+)"/)?.[1]).filter(Boolean),
      headers: {Referer: "https://www.leercapitulo.co/"}};
  }
}

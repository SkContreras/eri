// ==JiruHubExtension==
// @name         HentaiLA
// @package       hentaila.com
// @version       v0.1.3
// @author       サメeri
// @lang         es
// @type         bangumi
// @nsfw         true
// @license      MIT
// @webSite      https://hentaila.com
// @icon          https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/hentaila.com.png
// ==/JiruHubExtension==

const base = "https://hentaila.com";
function clean(s) {
  return s.replace(/&amp;/g, "&").replace(/&quot;/g, '"').replace(/&#39;/g, "'").trim();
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
  async createFilter() { return {}; }

  async html(url, referer = base + "/hub") {
    return this.request("", { headers: { "Miru-Url": url, Referer: referer } });
  }

  async listing(page, query) {
    const n = Math.max(1, Number(page) || 1);
    const html = await this.html(base + "/catalogo?page=" + n + (query ? "&search=" + encodeURIComponent(query) : ""));
    const items = [];
    for (const card of html.split("<article").slice(1)) {
      const body = card.split("</article>")[0];
      const link = body.match(/href="(\/media\/[\w-]+)"/);
      const image = body.match(/<img[^>]+src="([^"]+)"/);
      const title = body.match(/<h3[^>]*>([^<]+)</);
      if (link && title) items.push({ url: base + link[1], title: clean(title[1]), cover: image ? image[1] : "" });
    }
    return items;
  }

  async latest(page) { return this.listing(page, ""); }
  async search(query, page) { return query.trim() ? this.listing(page, query.trim()) : []; }

  async detail(url) {
    const html = await this.html(url);
    const meta = key => clean((html.match(new RegExp('property="og:' + key + '" content="([^"]*)"')) || [0, ""])[1]);
    const urls = [];
    const seen = new Set();
    const links = /href="(\/media\/[\w-]+\/([\d.]+))"/g;
    let m;
    while ((m = links.exec(html))) {
      if (base + m[1].slice(0, m[1].lastIndexOf("/")) !== url || seen.has(m[1])) continue;
      seen.add(m[1]);
      urls.push({ name: "Episodio " + m[2], url: base + m[1],
        ...(/^[1-9]\d*$/.test(m[2]) && Number.isSafeInteger(+m[2])
          ? { episodeNumber: +m[2] } : {}),
      });
    }
    await eriMarcar(this,urls,u=>this.html(u,url));
    return { title: meta("title").split(" | ")[0], cover: meta("image"), desc: meta("description"),
      episodes: [{ title: "Episodios", urls }] };
  }

  async watch(url) {
    const html = await this.html(url);
    (this.eriIdiomas ||= new Map()).set(url,eriIdioma(html));
    const embeds = /server:"(?:YourUpload|MP4Upload)",url:"(https:\/\/[^"]+)"/gi;
    let m;
    while ((m = embeds.exec(html))) {
      try {
        const player = await this.html(m[1], url);
        const source = player.match(/["'](https?:\/\/[^"'<>\s]+\.mp4(?:\?[^"'<>\s]*)?)["']/i);
        if (source) return { type: "mp4", url: clean(source[1]), headers: { Referer: m[1] }, subtitles: [] };
      } catch (_) { /* Intentar el siguiente servidor. */ }
    }
    return {type:"browser",url};
  }
}

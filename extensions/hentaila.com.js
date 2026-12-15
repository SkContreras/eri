// ==JiruHubExtension==
// @name         HentaiLA
// @package      hentaila.com
// @version      v0.1.1
// @author       サメeri
// @lang         es
// @type         bangumi
// @nsfw         true
// @license      MIT
// @webSite      https://hentaila.com
// @icon         https://hentaila.com/favicon.ico
// ==/JiruHubExtension==

const base = "https://hentaila.com";
function clean(s) {
  return s.replace(/&amp;/g, "&").replace(/&quot;/g, '"').replace(/&#39;/g, "'").trim();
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
    return { title: meta("title").split(" | ")[0], cover: meta("image"), desc: meta("description"),
      episodes: [{ title: "Episodios", urls }] };
  }

  async watch(url) {
    const html = await this.html(url);
    const embeds = /server:"(?:YourUpload|MP4Upload)",url:"(https:\/\/[^"]+)"/gi;
    let m;
    while ((m = embeds.exec(html))) {
      try {
        const player = await this.html(m[1], url);
        const source = player.match(/["'](https?:\/\/[^"'<>\s]+\.mp4(?:\?[^"'<>\s]*)?)["']/i);
        if (source) return { type: "mp4", url: clean(source[1]), headers: { Referer: m[1] }, subtitles: [] };
      } catch (_) { /* Intentar el siguiente servidor. */ }
    }
    throw new Error("Este episodio carece de un servidor MP4 compatible.");
  }
}

// ==JiruHubExtension==
// @name         MangaKatana
// @version v0.1.1
// @author       サメeri
// @lang         en
// @license      MIT
// @icon https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/mangakatana.com.png
// @package      mangakatana.com
// @type         manga
// @webSite      https://mangakatana.com
// ==/JiruHubExtension==

export default class extends Extension {
  async latest(page) { return this.search("", page); }

  text(html) {
    return html.replace(/<[^>]+>/g, "").replace(/&amp;/g, "&").replace(/&#0?39;/g, "'").trim();
  }

  async search(keyword, page = 1) {
    const path = page > 1 ? "/page/" + page : "/";
    const html = await this.request(path + (keyword ? "?search=" + encodeURIComponent(keyword) + "&search_by=book_name" : ""));
    const rows = [];
    for (const item of html.split(/<div class="item"/).slice(1)) {
      const title = item.match(/<h3 class="title">\s*<a[^>]*href="https:\/\/mangakatana\.com(\/manga\/[^"]+)"[^>]*>([\s\S]*?)<\/a>/);
      if (title) rows.push({title: this.text(title[2]), url: title[1], cover: item.match(/<img[^>]+src="([^"]+)"/)?.[1] || ""});
    }
    return rows;
  }

  async detail(path) {
    const html = await this.request(path);
    const urls = new Map();
    for (const m of html.matchAll(/href="https:\/\/mangakatana\.com(\/manga\/[^"/]+\/c[^"/]+)"[^>]*>([^<]+)<\/a>/g)) {
      if (m[1].startsWith(path + "/c")) urls.set(m[1], {name: this.text(m[2]), url: m[1]});
    }
    return {title: this.text(html.match(/<h1[^>]*>(.*?)<\/h1>/)[1]),
      cover: html.match(/property="og:image"\s+content="([^"]+)/)?.[1] || "",
      desc: this.text(html.match(/class="summary"[\s\S]*?<p[^>]*>([\s\S]*?)<\/p>/)?.[1] || ""),
      episodes: [{title: "en", urls: Array.from(urls.values()).reverse()}]};
  }

  async watch(path) {
    const html = await this.request(path);
    const list = html.match(/\bthzq\s*=\s*\[([^\]]+)\]/);
    if (!list) throw Error("MangaKatana no devolvió páginas");
    return {urls: Array.from(list[1].matchAll(/['"](https:\/\/[^'"]+)['"]/g), m => m[1]),
      headers: {Referer: "https://mangakatana.com/"}};
  }
}

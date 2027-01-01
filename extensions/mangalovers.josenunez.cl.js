// ==JiruHubExtension==
// @name         MangaLovers
// @version v0.1.1
// @author       サメeri
// @lang         es
// @license      MIT
// @icon https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/mangalovers.josenunez.cl.png
// @package      mangalovers.josenunez.cl
// @type         manga
// @webSite      https://mangalovers.josenunez.cl
// ==/JiruHubExtension==

export default class extends Extension {
  async latest(page) { return this.search("", page); }

  async search(keyword, page = 1) {
    const result = await this.request("/api/manga?page=" + page + "&limit=20&search=" + encodeURIComponent(keyword));
    return result.data.map(row => ({title: row.name, url: row.slug, cover: row.cover || row.fallbackCover}));
  }

  async detail(slug) {
    const book = await this.request("/api/manga/" + encodeURIComponent(slug));
    const urls = book.chapters.sort((a,b) => a.chapterNumber - b.chapterNumber)
      .map(ch => ({name: "Capítulo " + ch.name, url: slug + "/" + ch.id}));
    return {title: book.name, cover: book.cover || book.fallbackCover, desc: book.summary,
      format: book.type, episodes: [{title: "es", urls}]};
  }

  async watch(id) {
    const chapter = await this.request("/api/manga/capitulo/" + id + "/pages");
    return {urls: chapter.pages.map(p => p.url), headers: {Referer: "https://mangalovers.josenunez.cl/"}};
  }
}

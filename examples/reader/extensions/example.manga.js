// ==JiruHubExtension==
// @name         Viñetas de ejemplo
// @version      v1.0.0
// @author       サメeri
// @lang         es
// @license      MIT
// @package      example.manga
// @type         manga
// @webSite      https://example.org
// ==/JiruHubExtension==

export default class extends Extension {
  async latest(page) {
    return this.search("", page);
  }

  async search(query, page) {
    const rows = await this.request("/books?q=" + encodeURIComponent(query) + "&page=" + page);
    return rows.map(row => ({title: row.title, url: String(row.id), cover: row.cover}));
  }

  async detail(id) {
    const book = await this.request("/books/" + encodeURIComponent(id));
    const urls = book.chapters.map(ch => ({
      name: ch.title, url: String(ch.id),
      episodeNumber: Number.isInteger(ch.number) && ch.number > 0 ? ch.number : null
    }));
    return {title: book.title, cover: book.cover, desc: book.description,
      episodes: [{title: "Español", urls}]};
  }

  async watch(id) {
    const chapter = await this.request("/chapters/" + encodeURIComponent(id));
    return this.render(chapter);
  }

  async downloadEpisode(id) {
    const chapter = await this.request("/chapters/" + encodeURIComponent(id));
    return chapter.downloadable === true ? this.render(chapter) : null;
  }

  render(chapter) {
    return {urls: chapter.pages, headers: {Referer: "https://example.org/"}};
  }
}

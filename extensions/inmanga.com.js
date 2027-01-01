// ==JiruHubExtension==
// @name         InManga
// @version v0.1.1
// @author       サメeri
// @lang         es
// @license      MIT
// @icon https://raw.githubusercontent.com/SkContreras/eri/main/icons/extensions/inmanga.com.png
// @package      inmanga.com
// @type         manga
// @webSite      https://inmanga.com
// ==/JiruHubExtension==

export default class extends Extension {
  async latest(page) { return this.search("", page); }

  async search(keyword, page = 1) {
    const filter = {"generes[]": -1, queryString: keyword, skip: (page-1)*10,
      take: 10, sortby: 5, broadcastStatus: 0, onlyFavorites: false};
    const data = Object.keys(filter).map(k => encodeURIComponent("filter[" + k.replace("[]","") + "]" +
      (k.endsWith("[]") ? "[]" : "")) + "=" + encodeURIComponent(filter[k])).join("&");
    const html = await this.request("/manga/getMangasConsultResult", {method: "POST", data,
      headers: {"Content-Type":"application/x-www-form-urlencoded", "X-Requested-With":"XMLHttpRequest"}});
    return (html.match(/<a\s+href="\/ver\/manga\/[^"]+"[^>]*>[\s\S]*?<\/a>/gi) || []).map(a => ({
      url: a.match(/href="([^"]+)/)[1], cover: a.match(/data-src="([^"]+)/)?.[1] || "",
      title: a.match(/<h4[^>]*>([\s\S]*?)<\/h4>/i)?.[1].replace(/<[^>]+>/g,"").trim()
    })).filter(row => row.title);
  }

  async detail(url) {
    const id = url.split("/").pop().toLowerCase();
    const [html, list] = await Promise.all([this.request(url),
      this.request("/chapter/getall?mangaIdentification=" + id)]);
    const chapters = typeof list.data === "string" ? JSON.parse(list.data) : list.data;
    const urls = chapters.result.sort((a,b) => a.Number - b.Number).map(ch => ({
      name: "Capítulo " + ch.Number, url: id + "/" + ch.Identification.toLowerCase()}));
    return {title: html.match(/<h1[^>]*>([\s\S]*?)<\/h1>/i)[1].replace(/<[^>]+>/g,"").trim(),
      cover: "https://cdn1.intomanga.com/i/m/" + id + "/t/o/" + id + ".jpg",
      episodes: [{title: "es", urls}]};
  }

  async watch(id) {
    const [book, chapter] = id.split("/");
    const html = await this.request("/chapter/chapterIndexControls?identification=" + chapter,
      {headers: {"X-Requested-With": "XMLHttpRequest"}});
    const select = html.match(/<select[^>]*id="PageList"[^>]*>([\s\S]*?)<\/select>/i);
    if (!select) throw Error("InManga no devolvió el índice de páginas");
    const base = "https://cdn1.intomanga.com/i/m/" + book + "/c/" + chapter + "/o/";
    return {urls: Array.from(select[1].matchAll(/value="([a-f0-9-]{36})"/gi), m => base + m[1] + ".jpg"),
      headers: {Referer: "https://inmanga.com/"}};
  }
}

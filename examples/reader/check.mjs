import assert from "node:assert/strict";
import { createHash } from "node:crypto";
import { readFile, writeFile } from "node:fs/promises";
import { runInNewContext } from "node:vm";

const index = [];
for (const kind of ["manga", "novel"]) {
  const url = "extensions/example." + kind + ".js";
  const code = await readFile(new URL(url, import.meta.url), "utf8");
  const fields = Object.fromEntries([...code.matchAll(/@([a-zA-Z]+)\s+([^\r\n]+)/g)].map(m => [m[1], m[2]]));
  let downloadable = false;
  const book = {id: 8, title: "Obra", cover: "https://example.org/cover.jpg",
    chapters: [{id: "a/b", number: 12, title: "Doce"}]};
  class Extension {
    async request(path) {
      if (path === "/books?q=&page=1" || path === "/books?q=a%26b&page=2") return [book];
      if (path === "/books/8") return book;
      assert.equal(path, "/chapters/a%2Fb");
      return {downloadable, title: "Doce", paragraphs: ["Texto"], pages: ["https://example.org/1.png"]};
    }
  }
  const Source = runInNewContext(code.replace("export default class", "class Source") + "\nSource", {Extension});
  const source = new Source();
  assert.equal((await source.latest(1))[0].title, book.title);
  const item = (await source.search("a&b", 2))[0];
  const ep = (await source.detail(item.url)).episodes[0].urls[0];
  assert.equal(ep.episodeNumber, 12);
  const data = await source.watch(ep.url);
  assert.equal(kind === "manga" ? data.urls[0] : data.content[0], kind === "manga" ? "https://example.org/1.png" : "Texto");
  assert.equal(await source.downloadEpisode(ep.url), null);
  downloadable = true;
  assert.deepEqual(await source.downloadEpisode(ep.url), data);
  index.push({...fields, url, sha256: createHash("sha256").update(code).digest("hex")});
}
if (process.argv.includes("--index")) {
  await writeFile(new URL("index.json", import.meta.url), JSON.stringify(index, null, 2) + "\n");
}
console.log("Lectores de manga y novela verificados.");

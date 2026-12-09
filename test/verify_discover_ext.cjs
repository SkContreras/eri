const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
function extension(file) {
  const src = fs.readFileSync('extensions/' + file + '.js', 'utf8');
  const Type = vm.runInNewContext(src.replace('export default class extends Extension', '(class extends Extension') + ')',
      {Extension: class {}, encodeURIComponent});
  return new Type();
}
(async () => {
  const manga = extension('mangadex.org');
  manga.getSetting = async () => 'es';
  const row = {id:'one', attributes:{title:{es:'Mar'}, year:2021,
    tags:[{attributes:{name:{es:'Aventura'}}}]}, relationships:[{type:'cover_art',attributes:{fileName:'a.jpg'}}]};
  manga.req = async path => path.startsWith('/statistics') ? {statistics:{one:{follows:325}}} : {data:[row]};
  const [book] = await manga.latest(1);
  assert.equal(book.releaseDate,2021);
  assert.equal(book.popularity,325);
  assert.equal(book.tags[0],'Aventura');
  assert.ok(book.cover.endsWith('.256.jpg'));
  manga.req = async path => { if (path.startsWith('/statistics')) throw Error('offline'); return {data:[row]}; };
  assert.equal((await manga.search('Mar',1))[0].popularity,null);
  const anime = extension('jiruhublatino');
  anime.load = async () => [{id:'a',title:'A',genres:'Drama, Action',cover:'cover'}];
  assert.equal((await anime.latest(1))[0].tags.join(','),'Drama,Action');
  assert.equal((await anime.search('Drama',1))[0].releaseDate,null);
  console.log('MangaDex y JiruHub Latino devuelven metadatos y toleran campos ausentes.');
})().catch(e => {console.error(e);process.exitCode=1;});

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
  anime._catalog = async () => [{id:'a',title:'A',genres:'Drama, Action',cover:'cover'}];
  assert.equal((await anime.latest(1))[0].tags.join(','),'Drama,Action');
  assert.equal((await anime.search('Drama',1))[0].releaseDate,null);
  const flaky = extension('jiruhublatino');
  let now = 100000;
  let calls = 0;
  flaky._now = () => now;
  flaky.request = async () => {
    calls++;
    if (calls === 1 || calls === 3) throw Error('offline');
    return {animes: [{id:'a',title:'A',genres:'Drama',cover:'cover'}]};
  };
  await flaky.load();
  assert.equal(calls,0,'initialization works offline');
  await assert.rejects(flaky.latest(1), /offline/);
  assert.equal(flaky.animeList,null);
  await assert.rejects(flaky.latest(1), /retry shortly/);
  assert.equal(calls,1);
  now += 2000;
  const recovered = await Promise.all([flaky.latest(1),flaky.search('Drama',1)]);
  assert.equal(calls,2,'concurrent catalog fetch is shared');
  assert.equal(recovered[0][0].title,'A');
  assert.equal(recovered[1][0].title,'A');
  now += 600001;
  assert.equal((await flaky.latest(1))[0].title,'A','stale successful catalog survives outage');
  assert.equal(calls,3);
  now += 2000;
  assert.equal((await flaky.latest(1))[0].title,'A');
  assert.equal(calls,4,'catalog retries after cooldown');
  const malformed = extension('jiruhublatino');
  malformed.request = async () => ({unexpected: []});
  await assert.rejects(malformed.latest(1), /Invalid catalog/);
  assert.equal(malformed.animeList,null);
  console.log('MangaDex/JiruHub metadata, offline initialization, retries and coalescing passed.');
})().catch(e => {console.error(e);process.exitCode=1;});

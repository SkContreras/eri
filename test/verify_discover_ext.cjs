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
  const jk = extension('jkanime.net');
  const jkUrl = 'https://jkanime.net/series/';
  const jkCover = 'https://cdn.jkdesa.com/assets/images/animes/image/series.jpg';
  const jkHtml = `
    <meta property="og:image" content="${jkCover}">
    <meta name="csrf-token" content="fixture">
    <a href="${jkUrl}3/" id="uep">Último episodio</a>
    https://jkanime.net/ajax/episodes/5008/`;
  jk.html = async () => jkHtml;
  jk.request = async (_, options) => {
    assert.equal(options.method, 'POST');
    assert.equal(options.data, '_token=fixture');
    const page = Number(options.headers['Miru-Url'].at(-1));
    return {current_page: page, last_page: 2, data: page === 1
      ? [{number: 3, image: 'three.jpg'}, {number: 2, image: '../wrong.jpg'}]
      : [{number: 1, image: 'one.webp'}]};
  };
  const jkEpisodes = (await jk.detail(jkUrl)).episodes[0].urls;
  assert.equal(jkEpisodes.map(row => row.url).join(','), [1, 2, 3].map(n => jkUrl + n + '/').join(','));
  assert.equal(jkEpisodes[0].thumbnail, 'https://cdn.jkdesa.com/assets/images/animes/video/image_thumb/one.webp');
  assert.equal(jkEpisodes[1].thumbnail, undefined);
  assert.equal(jkEpisodes[2].thumbnail, 'https://cdn.jkdesa.com/assets/images/animes/video/image_thumb/three.jpg');
  jk.html = async () => jkHtml.replace(`<a href="${jkUrl}3/" id="uep">Último episodio</a>`, '');
  const jkUnnumbered = (await jk.detail(jkUrl)).episodes[0].urls;
  assert.equal(jkUnnumbered.length, 3);
  assert.equal(jkUnnumbered[0].thumbnail, jkEpisodes[2].thumbnail);
  jk.html = async () => jkHtml;
  jk.request = async () => { throw Error('offline'); };
  assert.equal((await jk.detail(jkUrl)).episodes[0].urls.length, 3);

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
  const full = extension('jiruhublatino');
  full._catalog = async () => [
    ...Array.from({length: 25}, (_, i) => ({id:'d'+i,title:'Drama '+i,genres:'Drama',year:2021})),
    {id:'f1',title:'Magic one',genres:'Fantasy',year:2024},
    {id:'f2',title:'Magic two',genres:'Fantasy',releaseDate:'2024-08-01'},
    {id:'f3',title:'Magic three',genres:'Fantasy',year:2023}
  ];
  const native = await full.createFilter();
  assert.equal(native.genre.options['tag:Fantasy'],'Fantasy');
  assert.equal(native.year.options['2024'],'2024');
  assert.equal((await full.latest(1)).length,20);
  assert.equal((await full.search('',1,{genre:['tag:Fantasy'],year:['2024']})).map(x=>x.id || x.url).join(','),'f1,f2');
  assert.equal((await full.search('Magic two',1,{genre:['tag:Fantasy']}))[0].title,'Magic two');
  assert.equal((await full.search('',2,{genre:['tag:Drama']})).length,5);
  assert.equal((await full.search('',1,{genre:['any'],year:['any']})).length,20);
  const tagId = '12345678-1234-1234-1234-123456789abc';
  let requested = '';
  manga.req = async path => {
    if (path === '/manga/tag') return {data:[{id:tagId,attributes:{name:{es:'Aventura'}}}]};
    if (path.startsWith('/statistics')) return {statistics:{}};
    requested = path;
    return {data:[row]};
  };
  const mangaFilters = await manga.createFilter();
  assert.equal(mangaFilters.genre.options[tagId],'Aventura');
  assert.equal(mangaFilters.year.options['2021'],'2021');
  await manga.search('',2,{genre:[tagId],year:['2021']});
  assert.ok(requested.includes('offset=30'));
  assert.ok(requested.includes('includedTags[]='+tagId));
  assert.ok(requested.includes('year=2021'));
  assert.ok(!requested.includes('title='));
  await manga.search('Mar',1,{genre:['any'],year:['any']});
  assert.ok(requested.includes('title=Mar'));
  assert.ok(!requested.includes('includedTags'));
  await assert.rejects(manga.search('',1,{genre:['invalid']}),/Invalid tag/);
  console.log('MangaDex/JiruHub metadata, offline recovery, and native filters passed.');
})().catch(e => {console.error(e);process.exitCode=1;});

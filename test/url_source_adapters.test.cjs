const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const test = require('node:test');
const vm = require('node:vm');

function extension(name) {
  const source = fs.readFileSync(path.join(__dirname, '..', 'extensions', name + '.js'), 'utf8');
  const Type = vm.runInNewContext(
    source.replace('export default class extends Extension', '(class extends Extension') + ')',
    {Extension: class {}, encodeURIComponent},
  );
  const instance = new Type();
  instance.getSetting = async () => '';
  return instance;
}

// Small fixtures preserve the public site's markup/data shapes without copying
// whole pages. TioAnime and AnimeAV1 shapes were checked against their public
// catalogue, Naruto search, and Naruto detail responses on 2026-12-11.
const tioCatalog = `
  <ul class="animes list-unstyled row">
    <li><article class="anime">
      <a href="/anime/naruto"><img src="/uploads/portadas/2.jpg"></a>
      <h3><a href="/anime/naruto">Naruto</a></h3>
    </article></li>
    <li><article class="anime">
      <a href="/anime/one-piece"><img data-src="/uploads/portadas/3.jpg" src="/placeholder.jpg"></a>
      <h3><a href="/anime/one-piece">One Piece</a></h3>
    </article></li>
  </ul>`;

function tioDetail(episodes = '[3,2,2,1]') {
  return `
    <meta property="og:image" content="https://tioanime.com/background.jpg">
    <img src="/uploads/portadas/2.jpg">
    <h1 class="title">Naruto</h1>
    <p class="sinopsis">Ninja &amp; amigos.</p>
    <script>var anime_info = ["2","naruto","Naruto"];
      var episodes = ${episodes};</script>`;
}

test('TioAnime loads a paginated catalogue with real detail URLs and posters', async () => {
  const source = extension('tioanime');
  source.request = async (_, options) => {
    assert.equal(options.headers['Miru-Url'], 'https://tioanime.com/directorio?p=2');
    assert.equal(options.headers.Referer, 'https://tioanime.com/directorio');
    return tioCatalog;
  };
  const rows = await source.latest(2);
  assert.equal(rows.length, 2);
  assert.equal(rows[0].title, 'Naruto');
  assert.equal(rows[0].url, 'https://tioanime.com/anime/naruto');
  assert.equal(rows[1].cover, 'https://tioanime.com/uploads/portadas/3.jpg');
});

test('TioAnime search encodes the query and preserves a genuine empty result', async () => {
  const source = extension('tioanime');
  source.request = async (_, options) => {
    assert.equal(options.headers['Miru-Url'], 'https://tioanime.com/directorio?q=Naruto%20%26%20amigos&p=1');
    return tioCatalog;
  };
  assert.equal((await source.search(' Naruto & amigos ', 1)).length, 2);
  source.request = async () => '<main><ul class="animes list-unstyled row">\n </ul></main>';
  assert.equal((await source.search('no matches', 1)).length, 0);
});

test('TioAnime propagates request failures and rejects unrecognized catalogue HTML', async () => {
  const source = extension('tioanime');
  source.request = async () => {throw new Error('HTTP 403');};
  await assert.rejects(source.latest(1), /HTTP 403/);
  await assert.rejects(source.search('Naruto', 1), /HTTP 403/);
  for (const html of ['', '<h1>Temporarily unavailable</h1>', '<ul class="animes"><li>Unexpected card</li></ul>']) {
    source.request = async () => html;
    await assert.rejects(source.latest(1), /catálogo de TioAnime/);
  }
});

test('TioAnime preserves absolute numbers and links for descriptive episode labels', async () => {
  const source = extension('tioanime');
  source.request = async () => '<h1 class="title">Series</h1>' +
    Array.from({length:25}, (_, i) =>
      '<a href="/ver/series-' + (25-i) + '">Título del capítulo</a>').join('');
  const rows = (await source.detail('/anime/series')).episodes[0].urls;
  assert.equal(rows.length, 25);
  for (const [i, row] of rows.entries()) {
    assert.equal(row.episodeNumber, i + 1);
    assert.equal(row.url, 'https://tioanime.com/ver/series-' + (i + 1));
  }
});

test('TioAnime detail builds the complete sorted, deduplicated script episode list', async () => {
  const source = extension('tioanime');
  source.request = async (_, options) => {
    assert.equal(options.headers['Miru-Url'], 'https://tioanime.com/anime/naruto');
    return tioDetail();
  };
  const detail = await source.detail('/anime/naruto');
  assert.equal(detail.title, 'Naruto');
  assert.equal(detail.cover, 'https://tioanime.com/uploads/portadas/2.jpg');
  assert.equal(detail.desc, 'Ninja & amigos.');
  assert.equal(detail.episodes.length, 1);
  assert.equal(detail.episodes[0].urls.map(row => row.url).join(','),
    [1, 2, 3].map(n => 'https://tioanime.com/ver/naruto-' + n).join(','));
});

test('TioAnime also reads episode links and permits an explicitly empty episode array', async () => {
  const source = extension('tioanime');
  source.request = async () => `<h1 class="title">Naruto</h1>
    <a href="/ver/naruto-2">Episodio 2</a>
    <a href="/ver/naruto-1">Episodio 1</a>
    <a href="/ver/naruto-2">Episodio 2</a>`;
  const rows = (await source.detail('/anime/naruto')).episodes[0].urls;
  assert.equal(rows.length, 2);
  assert.equal(rows[0].url, 'https://tioanime.com/ver/naruto-1');
  source.request = async () => tioDetail('[]');
  assert.equal((await source.detail('/anime/naruto')).episodes.length, 0);
});

test('TioAnime detail cannot turn missing or malformed episode data into success', async () => {
  const source = extension('tioanime');
  source.request = async () => {throw new Error('network unavailable');};
  await assert.rejects(source.detail('/anime/naruto'), /network unavailable/);
  for (const html of ['', '<title>Not Found</title>', '<h1 class="title">Naruto</h1>', tioDetail('[null]'), tioDetail('[invalid]')]) {
    source.request = async () => html;
    await assert.rejects(source.detail('/anime/naruto'), /TioAnime/);
  }
});

// AnimeAV1's Svelte data is an indexed table, including shared references to
// category labels and page numbers. These are wire fixtures, not decoded mocks.
function avCatalog(currentPage = 1, totalPages = 3, results = [2, 8]) {
  return {type: 'data', nodes: [null, {type: 'data', data: [{user: 1}, null]}, {
    type: 'data', data: [
      {results: 1, pagination: 13}, results,
      {id: 3, title: 4, slug: 5, category: 6}, '190', 'Naruto', 'naruto', {name: 7}, 'TV Anime',
      {id: 9, title: 10, slug: 11, category: 12}, '6', 'One Piece', 'one-piece', {name: 7},
      {currentPage: 14, totalPages: 15}, currentPage, totalPages,
    ],
  }]};
}

function avDetail(episodes = [7, 9, 11]) {
  return {type: 'data', nodes: [null, {type: 'data', data: [
    {media: 1}, {id: 2, title: 3, slug: 4, synopsis: 5, episodes: 6},
    '190', 'Naruto', 'naruto', 'Ninja y amigos.', episodes,
    {number: 8}, 1, {number: 10}, 2, {number: 12}, 3,
  ]}]};
}

test('AnimeAV1 decodes catalogue wire data and requests the selected page', async () => {
  const source = extension('animeav1.com');
  source.request = async (_, options) => {
    assert.equal(options.headers['Miru-Url'], 'https://animeav1.com/catalogo/__data.json?page=2');
    return avCatalog(2);
  };
  const rows = await source.latest(2);
  assert.equal(rows.length, 2);
  assert.equal(rows[0].title, 'Naruto');
  assert.equal(rows[0].url, 'https://animeav1.com/media/naruto');
  assert.equal(rows[0].cover, 'https://cdn.animeav1.com/covers/190.jpg');
  assert.equal(rows[1].subIndicator, 'TV Anime');
});

test('AnimeAV1 search encodes text, rejects repeated pages, and accepts zero matches', async () => {
  const source = extension('animeav1.com');
  source.request = async (_, options) => {
    assert.equal(options.headers['Miru-Url'], 'https://animeav1.com/catalogo/__data.json?page=1&search=Naruto%20%26%20amigos');
    return avCatalog();
  };
  assert.equal((await source.search(' Naruto & amigos ', 1)).length, 2);
  source.request = async () => avCatalog(1);
  assert.equal((await source.latest(2)).length, 0);
  source.request = async () => avCatalog(1, 0, []);
  assert.equal((await source.search('no matches', 1)).length, 0);
});

test('AnimeAV1 detail expands every episode in its wire data', async () => {
  const source = extension('animeav1.com');
  source.request = async (_, options) => {
    assert.equal(options.headers['Miru-Url'], 'https://animeav1.com/media/naruto/__data.json');
    return avDetail();
  };
  const detail = await source.detail('https://animeav1.com/media/naruto/');
  assert.equal(detail.title, 'Naruto');
  assert.equal(detail.desc, 'Ninja y amigos.');
  assert.equal(detail.episodes[0].urls.map(row => row.url).join(','),
    [1, 2, 3].map(n => 'https://animeav1.com/media/naruto/' + n).join(','));
  source.request = async () => avDetail([]);
  assert.equal((await source.detail('https://animeav1.com/media/naruto')).episodes.length, 0);
});

test('AnimeAV1 forwards release metadata without treating provider IDs as MAL IDs', async () => {
  const source = extension('animeav1.com');
  const response = avDetail();
  const data = response.nodes.at(-1).data;
  source.request = async () => response;
  const load = () => source.detail('https://animeav1.com/media/naruto');
  assert.equal((await load()).malId, undefined);
  Object.assign(data[1], {malId: 13, aka: 14, startDate: 16, episodesCount: 17, category: 18});
  data.push('20', {'ja-jp': 15}, 'ナルト', '2002-10-03', 220, {malId: 19}, 'TV');
  const detail = await load();
  assert.equal(detail.malId, 20);
  assert.equal(detail.altTitles[0], 'ナルト');
  assert.equal(detail.releaseDate, '2002-10-03');
  assert.equal(detail.episodeCount, 220);
  assert.equal(detail.format, 'TV');
  for (const invalid of [true, null, 0, -1, '20x', '0', 1.2]) {
    data[13] = invalid;
    assert.equal((await load()).malId, undefined);
  }
});

test('AnimeAV1 rejects missing wire data and preserves network errors', async () => {
  const source = extension('animeav1.com');
  for (const body of [{nodes: []}, {nodes: [{type: 'error', status: 403}]}, '<h1>Unavailable</h1>']) {
    source.request = async () => body;
    await assert.rejects(source.latest(1), /AnimeAV1 no devolvió/);
  }
  source.request = async () => {throw new Error('HTTP 503');};
  await assert.rejects(source.latest(1), /HTTP 503/);
  await assert.rejects(source.detail('https://animeav1.com/media/naruto'), /HTTP 503/);
});

test('AnimeAV1 skips an unsupported MP4 without losing server choices or changing audio', async () => {
  const source = extension('animeav1.com');
  const episode = 'https://animeav1.com/media/sample/1';
  const sub = 'https://player.example/sub', dub = 'https://player.example/dub';
  source.data = async () => ({embeds: {
    SUB: [
      {server: 'HLS', url: 'https://player.example/page'},
      {server: 'YourUpload', url: 'https://player.example/redirect'},
      {server: 'MP4Upload', url: sub},
    ],
    DUB: [{server: 'MP4Upload', url: dub}],
  }});
  const calls = [];
  source.get = async url => {
    calls.push(url);
    if (url.endsWith('/page')) return '<video></video>';
    if (url.endsWith('/redirect')) return "file: 'https://media.example:8161/bad.mp4'";
    return '<video src="https://media.example:183/' + (url === dub ? 'dub' : 'sub') + '.mp4"></video>';
  };
  const result = await source.watch(episode);
  assert.equal(result.type, 'mp4');
  assert.equal(result.url, 'https://media.example:183/sub.mp4');
  assert.equal(result.downloadAllowed, false);
  assert.equal(result.headers.Referer, sub);
  assert.equal(result.headers['X-Primary-Server'], 'SUB · MP4Upload');
  assert.deepEqual(Object.keys(JSON.parse(result.headers['X-Servers'])),
    ['SUB · HLS', 'SUB · YourUpload', 'SUB · MP4Upload']);
  assert.equal(Object.keys(result.serverChoices).length, 4);
  assert.ok(!calls.includes(dub));
  assert.equal((await source.watch(result.serverChoices['DUB · MP4Upload'])).url,
    'https://media.example:183/dub.mp4');
  assert.equal((await source.watch(result.serverChoices['SUB · YourUpload'])).type, 'browser');
});

test('AnimeAV1 tries later sources on the same page and keeps ordinary HLS playable', async () => {
  const source = extension('animeav1.com');
  source.get = async () => [
    '<source src="https://media.example:183/blocked.m3u8">',
    '<source src="https://media.example:183/blocked.mp4#frag">',
    '<source src="https://media.example:8161/unusable.mp4">',
    '<source src="https://media.example:443/master.m3u8?a=1&amp;b=2">',
  ].join('');
  const result = await source.watch('https://player.example/embed');
  assert.equal(result.type, 'hls');
  assert.equal(result.url, 'https://media.example:443/master.m3u8?a=1&b=2');
  assert.equal(result.headers.Referer, 'https://player.example/embed');
});

test('AnimeAV1 keeps restricted ports out of web requests and server headers', async () => {
  const source = extension('animeav1.com');
  const blocked = ['https://cdn.example:8161/a.mp4', 'https://cdn.example:183/embed',
    'https://cdn.example:183/a.m3u8', 'https://127.0.0.1:183/a.mp4',
    'https://user@cdn.example:183/a.mp4', 'https://host.local:183/a.mp4'];
  let requests = 0;
  source.get = async () => { requests++; return ''; };
  for (const url of blocked) await assert.rejects(source.watch(url), /Servidor no válido/);
  source.data = async () => ({embeds: {SUB: [
    ...blocked.map(url => ({server: 'Unavailable', url})),
    {server: 'MP4', url: 'https://video.example:183/a.mp4'},
    {server: 'Backup', url: 'https://player.example/backup'},
  ]}});
  const result = await source.watch('https://animeav1.com/media/sample/1');
  assert.equal(result.url, 'https://video.example:183/a.mp4');
  assert.deepEqual(Object.keys(JSON.parse(result.headers['X-Servers'])), ['SUB · Backup']);
  assert.equal(requests, 0);
});

// JKAnime's public Naruto page advertises 220 completed episodes. Direct
// catalogue fetching was HTTP 403 during the audit; these tests exercise the
// existing markup/AJAX contract without bypassing that restriction.
function jkCatalog(page = 1) {
  return 'var animes = ' + JSON.stringify({current_page: page, data: [
    {title: 'Naruto &amp; amigos', url: 'https://jkanime.net/naruto/', image: 'https://cdn.jkdesa.com/assets/images/animes/image/naruto.jpg'},
    {title: 'One Piece', url: 'https://jkanime.net/one-piece/', image: 'https://cdn.jkdesa.com/assets/images/animes/image/one-piece.jpg'},
  ]}) + ';';
}

function jkDetail(extra = '') {
  return `<meta property="og:title" content="Naruto - anime Naruto online JkAnime">
    <meta property="og:image" content="https://cdn.jkdesa.com/assets/images/animes/image/naruto.jpg">
    <meta name="description" content="Ninja &amp; amigos.">${extra}`;
}

test('JKAnime loads catalogue rows and stops when the server repeats an earlier page', async () => {
  const source = extension('jkanime.net');
  source.request = async (_, options) => {
    assert.equal(options.headers['Miru-Url'], 'https://jkanime.net/directorio?p=2');
    return jkCatalog(2);
  };
  const rows = await source.latest(2);
  assert.equal(rows.length, 2);
  assert.equal(rows[0].title, 'Naruto & amigos');
  assert.equal(rows[0].url, 'https://jkanime.net/naruto/');
  source.request = async () => jkCatalog();
  assert.equal((await source.latest(2)).length, 0);
});

test('JKAnime rejects malformed catalogue pagination instead of declaring no results', async () => {
  const source = extension('jkanime.net');
  for (const html of ['', '<h1>Access denied</h1>', 'var animes = {"error":"unavailable"};', 'var animes = {"current_page":1};']) {
    source.request = async () => html;
    await assert.rejects(source.latest(1), /directorio de JKAnime/);
  }
  source.request = async () => {throw new Error('HTTP 403');};
  await assert.rejects(source.latest(1), /HTTP 403/);
});

test('JKAnime search reads catalogue cards and does not repeat its first page', async () => {
  const source = extension('jkanime.net');
  let calls = 0;
  source.request = async (_, options) => {
    calls++;
    assert.equal(options.headers['Miru-Url'], 'https://jkanime.net/buscar/Naruto%20Shippuden/');
    return `<div class="anime__item"><div data-setbg="https://cdn.jkdesa.com/poster.jpg"></div>
      <h5><a href="https://jkanime.net/naruto-shippuden/">Naruto Shippuden</a></h5></div>`;
  };
  const rows = await source.search(' Naruto Shippuden ', 1);
  assert.equal(rows.length, 1);
  assert.equal(rows[0].cover, 'https://cdn.jkdesa.com/poster.jpg');
  assert.equal((await source.search('Naruto Shippuden', 2)).length, 0);
  assert.equal(calls, 1);
});

test('JKAnime completed detail uses the published episode count', async () => {
  const source = extension('jkanime.net');
  source.request = async () => jkDetail('<span class="finished">Concluido</span><li><span>Episodios:</span> 220</li>');
  const detail = await source.detail('https://jkanime.net/naruto/');
  assert.equal(detail.title, 'Naruto');
  assert.equal(detail.desc, 'Ninja & amigos.');
  assert.equal(detail.episodes[0].urls.length, 220);
  assert.equal(detail.episodes[0].urls[219].url, 'https://jkanime.net/naruto/220/');
});

test('JKAnime keeps the saved Hazurewaku episode when the artwork request fails', async () => {
  const source = extension('jkanime.net');
  const url = 'https://jkanime.net/hazurewaku-no-joutai-ijou-skill-de-saikyou-ni-natta-ore-ga-subete-wo-juurin-suru-made/';
  const title = 'Hazurewaku no &quot;Joutai Ijou Skill&quot; de Saikyou ni Natta Ore ga Subete wo Juurin suru made';
  const html = jkDetail('<div class="enemision finished">Concluido</div>' +
    '<meta name="csrf-token" content="fixture">https://jkanime.net/ajax/episodes/3780/')
    .replace('Naruto - anime', title + ' - anime');
  for (const count of ['<dt class="t-dark">Episodios</dt> <dd class="col-7">12</dd>',
    '<span class="anime-tag t-dark d-bg b-dark">12 episodios</span>']) {
    source.request = async (_, options) => {
      if (options.method === 'POST') throw new Error('artwork unavailable');
      return html + count;
    };
    const detail = await source.detail(url);
    assert.equal(detail.title, title.replaceAll('&quot;', '"'));
    const rows = detail.episodes[0].urls;
    assert.equal(rows.length, 12);
    assert.equal(rows[9].name, 'Episodio 10');
    assert.equal(rows[9].episodeNumber, 10);
    assert.equal(rows[9].url, url + '10/');
  }
});

test('JKAnime does not generate future episodes or trust invalid totals', async () => {
  const source = extension('jkanime.net');
  for (const extra of [
    '<span class="anime-tag">12 episodios</span><dt>Episodios</dt><dd>12</dd>',
    '<div class="finished">Concluido</div><dt>Episodios</dt><dd>99999999</dd>',
  ]) {
    source.request = async () => jkDetail(extra);
    await assert.rejects(source.detail('https://jkanime.net/demo/'), /lista de episodios/);
  }
});

test('JKAnime detail follows all episode AJAX pages and validates their pagination', async () => {
  const source = extension('jkanime.net');
  let calls = 0;
  const html = jkDetail('<meta name="csrf-token" content="fixture-token">https://jkanime.net/ajax/episodes/2/');
  source.request = async (_, options) => {
    if (options.headers['Miru-Url'] === 'https://jkanime.net/naruto/') return html;
    calls++;
    assert.equal(options.method, 'POST');
    assert.equal(options.data, '_token=fixture-token');
    const page = Number(options.headers['Miru-Url'].split('/').at(-1));
    return {current_page: page, last_page: 2, data: page === 1
      ? [{number: 1, image: 'one.jpg'}, {number: 2, image: '../untrusted.jpg'}]
      : [{number: 3, image: 'three.webp'}]};
  };
  const episodes = (await source.detail('https://jkanime.net/naruto/')).episodes[0].urls;
  assert.equal(calls, 2);
  assert.equal(episodes.length, 3);
  assert.equal(episodes[0].thumbnail, 'https://cdn.jkdesa.com/assets/images/animes/video/image_thumb/one.jpg');
  assert.equal(episodes[1].thumbnail, undefined);
  assert.equal(episodes[2].url, 'https://jkanime.net/naruto/3/');
  source.request = async (_, options) => options.method === 'POST'
    ? {current_page: 1, last_page: 0, data: []} : html;
  await assert.rejects(source.detail('https://jkanime.net/naruto/'), /Paginación de episodios/);
});

test('JKAnime retains known episode URLs if optional artwork fails', async () => {
  const source = extension('jkanime.net');
  source.request = async (_, options) => {
    if (options.method === 'POST') throw new Error('artwork unavailable');
    return jkDetail('<a href="https://jkanime.net/naruto/3/" id="uep">Último episodio</a>' +
      '<meta name="csrf-token" content="fixture-token">https://jkanime.net/ajax/episodes/2/');
  };
  assert.equal((await source.detail('https://jkanime.net/naruto/')).episodes[0].urls.length, 3);
});

test('JKAnime detail requires episode evidence but accepts an explicitly empty AJAX list', async () => {
  const source = extension('jkanime.net');
  source.request = async () => jkDetail();
  await assert.rejects(source.detail('https://jkanime.net/naruto/'), /lista de episodios de JKAnime/);
  source.request = async (_, options) => options.method === 'POST'
    ? {current_page: 1, last_page: 1, data: []}
    : jkDetail('<meta name="csrf-token" content="fixture-token">https://jkanime.net/ajax/episodes/2/');
  assert.equal((await source.detail('https://jkanime.net/naruto/')).episodes.length, 0);
});

test('AnimeYT accepts compact links and reordered attributes, and preserves other blocks on failure', async () => {
  const source = extension('animeyt.cc');
  const card = "<article class='featured aniyt-episode-card'><a href='/2/anime/river-capitulo-2/' class='aniyt-episode-media cover'></a>" +
    "<span class='aniyt-card-code selected'><b>EP 02</b></span></article>";
  source.request = async (_, options) => {
    const url = options.headers['Miru-Url'];
    if (url.includes('block=2')) throw Error('HTTP 403');
    if (url.includes('block=3')) return {data: {html: card + "<a href='/1/anime/river-capitulo-1/'>EP 01</a>"}};
    return "<meta content='River' property='og:title'>" + card +
      "<div data-abismo-episode-browser data-blocks='3' data-anime-id='87' data-endpoint='/episodes'></div>" +
      "<select name='ep_bloque'><option selected value='1'></option><option value='2'></option><option value='3'></option></select>" +
      "<a href='/5/anime/another-capitulo-5/'>EP 05</a>" +
      "<a href='https://other.example/4/anime/river-capitulo-4/'>EP 04</a>";
  };
  const detail = await source.detail('/tv/river/');
  assert.equal(detail.title, 'River');
  const items = detail.episodes[0].urls;
  assert.equal(items.map(e => e.episodeNumber).join(','), '1,2');
  assert.equal((await source.watch(items[0].url)).url, 'https://animeyt.cc/1/anime/river-capitulo-1/');
  await assert.rejects(source.detail('https://other.example/fake/'));
});

test('AnimeX keeps the actual route and uses the internal slug only for episode lookup', async () => {
  const source = extension('animex.one');
  const page = 'https://animex.one/anime/river-7';
  source.request = async (_, options) => {
    const url = options.headers['Miru-Url'];
    if (url === page + '/__data.json') return {nodes: [null, {data: [{animeInfo: 1},
      {titleEnglish: 2, slug: 3, status: 4}, 'River: New Name', 'river-xx', 'FINISHED']}]};
    assert.equal(url, 'https://pp.animex.one/rest/api/episodes?id=river-xx');
    return {episodes: [null, {number: 3, hasDub: true}, {number: 2, hasDub: false}, {number: 3, hasSub: true},
      {number: 1, hasSub: true, img: 'https://images.example/1.jpg'}]};
  };
  const detail = await source.detail(page + '/?from=search');
  const items = detail.episodes[0].urls;
  assert.equal(items.map(e => e.episodeNumber).join(','), '1,3');
  assert.equal(items[0].thumbnail, 'https://images.example/1.jpg');
  assert.equal((await source.watch(items[0].url)).url, 'https://animex.one/watch/river-7-episode-1');
});

test('AnimeX recovers only the selected title’s published links when the API fails', async () => {
  const source = extension('animex.one');
  source.request = async (_, options) => {
    if (options.headers['Miru-Url'].endsWith('.json')) throw Error('API unavailable');
    return '<h1>River</h1><a href="/watch/river-7-episode-3">Ep. 3</a>' +
      '<a href="/watch/other-2-episode-1">Otro</a><a href="https://other.example/watch/river-7-episode-4">Otro</a>';
  };
  const detail = await source.detail('/anime/river-7');
  assert.equal(detail.title, 'River');
  assert.equal(detail.episodes[0].urls.length, 1);
  assert.equal(detail.episodes[0].urls[0].episodeNumber, 3);
  await assert.rejects(source.detail('https://fake.example/anime/river-7'));
  await assert.rejects(source.watch('https://fake.example/watch/river-7-episode-1'));
});

test('the dedicated TioHentai reader returns episode groups for the imported domain', async () => {
  const source = extension('tiohentai');
  source.request = async () => '<h1 class="title">River</h1><script>' +
    'var anime_info = ["1", "river", "River"]; var episodes = [2, 1, 2];</script>';
  const detail = await source.detail('https://tiohentai.com/anime/river');
  assert.equal(detail.title, 'River');
  assert.equal(detail.episodes[0].urls.map(e => e.url).join(','),
    'https://tiohentai.com/ver/river-1,https://tiohentai.com/ver/river-2');
});

test('TioAnime keeps the audio prefix on matching primary, mirrors and referers', async () => {
  const source = extension('tioanime');
  const embed = 'https://video.example/player';
  const episode = 'https://tioanime.com/ver/demo-1';
  source.request = async () => '<meta name="title" content="Demo 1 sub español - TioAnime" />' +
    '<script>var videos = [["Video","' + embed + '"]];</script><div>Latino</div>';
  source._extract = async () => ({type:'mp4', url:'https://video.example/film.mp4'});
  const result = await source.watch(episode);
  const name = result.headers['X-Primary-Server'];
  assert.equal(name,'SUB · Video');
  assert.equal(JSON.parse(result.headers['X-Servers'])[name],embed);
  assert.ok(JSON.parse(result.headers['X-Server-Referers'])[name]);
  source.request = async () => '<meta name="title" content="Demo 1 Latino" />' +
    '<script>var videos = [["Video","' + embed + '"]];</script><div>Sub español</div>';
  assert.equal((await source.watch(episode)).headers['X-Primary-Server'],'Video');
});

test('JKAnime retains the episode language even when the first result only has a page', async () => {
  const source = extension('jkanime.net');
  const episode = 'https://jkanime.net/demo/1/';
  source.html = async url => url === episode ?
    '<title>Demo 1 Sub Español Online gratis — JkAnime</title><p>Latino</p>' +
    'video[0] = \'<iframe src="https://jkanime.net/jkplayer/1/"></iframe>\';' : '';
  const result = await source.watch(episode);
  assert.equal(result.type,'browser');
  assert.deepEqual(Object.keys(JSON.parse(result.headers['X-Servers'])),['SUB · Opción 1']);
});

test('TioAnime prefers native mirrors and keeps web-only options for manual selection', async () => {
  const source = extension('tioanime');
  const episode = 'https://tioanime.com/ver/demo-2';
  const mega = 'https://mega.nz/embed/demo';
  const voe = 'https://voe.sx/e/film';
  const upload = 'https://www.yourupload.com/embed/demo';
  const requests = [];
  source.request = async (_, {headers}) => {
    const url = headers['Miru-Url'];
    requests.push(url);
    if (url === episode) return '<script>const videos = ' + JSON.stringify([
      ['Mega', mega], ['YourUpload', upload], ['Opción', '//voe.sx/e/film'],
      ['Duplicado', voe], ['Invalid', 'javascript:void(0)'], ['Private', 'https://127.0.0.1/player'],
    ]) + '</script>';
    if (url === upload) return 'file: "https://cdn.example:8161/demo.mp4"';
  };
  source._watchVoe = async () => ({type:'mp4',url:'https://video.example/film.mp4'});
  const result = await source.watch(episode);
  assert.equal(result.type, 'mp4');
  assert.equal(result.browserFallbackUrl, episode);
  assert.deepEqual(Object.keys(result.serverChoices), ['Opción','YourUpload','Mega']);
  assert.deepEqual(JSON.parse(result.headers['X-Servers']), {...result.serverChoices});
  assert.equal(result.headers['X-Primary-Server'], 'Opción');
  assert.equal((await source.watch(mega)).type, 'browser');
  assert.deepEqual(requests, [episode]);
  assert.equal((await source.watch(upload)).type, 'browser');
  source._watchVoe = async () => { throw Error('offline'); };
  assert.equal((await source.watch(episode)).type, 'browser');
  assert.ok(!requests.includes(mega));
});

test('TioAnime handles direct HLS and MP4 and falls through to a playable backup', async () => {
  const source = extension('tioanime');
  const hls = 'https://cdn.example/master.m3u8?v=1';
  const mp4 = 'https://cdn.example/demo.mp4?v=2';
  const upload = 'https://www.yourupload.com/embed/demo';
  source.request = async (_, {headers}) => headers['Miru-Url'] === upload
    ? 'file: "' + mp4 + '"'
    : 'var videos = [["Voe","https://voe.sx/demo"],["YourUpload","' + upload + '"]];';
  source._watchVoe = async () => ({type:'mp4',url:'https://media.example:8161/bad.mp4'});
  const result = await source.watch('/ver/demo');
  assert.equal(result.url, mp4);
  assert.equal(result.headers['X-Primary-Server'], 'YourUpload');
  assert.equal(result.headers.Referer, upload);
  assert.equal((await source.watch(hls)).type, 'hls');
  assert.equal((await source.watch(mp4)).type, 'mp4');
});

test('TioAnime limits optional YourUpload playback to the known MP4 host and provider', async () => {
  const source = extension('tioanime');
  const embed = 'https://www.yourupload.com/embed/demo';
  const mp4 = 'https://vidcache.net:8161/video/demo.mp4?token=demo';
  let file = mp4;
  source.request = async (_, {headers}) => headers['Miru-Url'].includes('/ver/')
    ? 'var videos = [["YourUpload","' + embed + '"]];' : 'file: "' + file + '"';
  assert.equal((await source.watch(embed)).type, 'browser');
  source.getSetting = async key => key === 'youruploadNative' ? 'true' : '';
  for (const link of [embed, '/ver/demo']) {
    const result = await source.watch(link);
    assert.equal(result.type, 'mp4');
    assert.equal(result.url, mp4);
    assert.equal(result.headers.Referer, embed);
    assert.equal(result.downloadAllowed, false);
  }
  assert.equal((await source.watch('https://yourupload.example/embed/demo')).type,'browser');
  for (file of ['https://vidcache.net.example:8161/demo.mp4','https://vidcache.net:8162/demo.mp4',
    'https://vidcache.net:8161/demo.m3u8','https://vidcache.net:8161/demo.mp4#other']) {
    assert.equal((await source.watch(embed)).type,'browser');
  }
});

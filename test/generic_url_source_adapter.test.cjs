const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const test = require('node:test');

// Neutral, synthetic HTML only. No test contacts a website or executes its JS.
const template = fs.readFileSync(path.join(__dirname, '../assets/js/url_source_adapter.js'), 'utf8');
const HOME = 'https://catalogue.example/library/';
const card = (title, href, image = '/covers/poster.jpg') =>
  `<article class="card"><a href="${href}"><img src="${image}" alt="${title}"><h2>${title}</h2></a></article>`;

function fixture(pages, options = {}) {
  const url = options.url || HOME;
  const name = options.name || 'Public Catalogue';
  const reader = options.desktop ? template.replace('const siteRules = null;', () =>
    fs.readFileSync(path.join(__dirname, '../assets/desktop/site_rules.js'), 'utf8')) : template;
  const script = reader.replace('__ERI_SOURCE_URL__', JSON.stringify(url))
    .replace('__ERI_SOURCE_NAME__', JSON.stringify(name))
    .replace('export default class extends Extension', 'class GenericSource extends Extension');
  const Type = vm.runInNewContext(script + '\nGenericSource;', {
    Extension: class {}, URL: undefined, DOMParser: undefined,
  });
  const adapter = new Type();
  const calls = [];
  adapter.request = async (suffix, request) => {
    assert.equal(suffix, '');
    assert.equal(request.publicSource, true, 'every fetch uses the public transport');
    assert.equal(request.timeoutMs, 8000);
    assert.equal(request.headers.Accept, 'text/html,application/xhtml+xml');
    assert.equal(request.headers.Referer, url);
    assert.equal(request.headers.Cookie, undefined);
    assert.equal(request.headers.Range, undefined);
    const requested = request.headers['Miru-Url'];
    const target = new URL(requested), source = new URL(url);
    assert.ok(target.origin === source.origin || (source.protocol === 'http:' && !source.port &&
      target.protocol === 'https:' && !target.port && target.hostname === source.hostname),
    'only same-origin pages or a same-host HTTP:80 to HTTPS:443 upgrade are fetched');
    calls.push(requested);
    if (!(requested in pages)) throw Error('Unexpected request: ' + requested);
    const value = pages[requested];
    if (value instanceof Error) throw value;
    return typeof value === 'function' ? value() : value;
  };
  return {adapter, calls};
}

const plain = value => JSON.parse(JSON.stringify(value));

test('extracts actual article cards, resolves URLs, and merges duplicate cover/title anchors', async () => {
  const url = 'https://catalogue.example/library/index.html';
  const {adapter, calls} = fixture({[url]: `<!doctype html><html><body>
    <nav>${card('Navigation card', '/menu-card')}</nav>
    <article class="card">
      <a href="../series/forest/?utm_source=test#cover"><img data-src="//images.example/forest.jpg" alt="Forest &amp; River"></a>
      <header><h2><a href="../series/forest/#title">Forest &amp; River</a></h2></header>
    </article>
    ${card('Sky Trails', '../series/sky', 'covers/sky.jpg')}
    <aside>${card('Sidebar link', '/sidebar-link')}</aside>
    <div class="sponsored">${card('Advertisement', '/paid-video')}</div>
    ${card('Sign up offer', '/register')}
    ${card('About us', '/about')}
    ${card('Unsafe URL', 'javascript:alert(1)')}
    ${card('External catalogue', 'https://elsewhere.example/series')}
    <footer>${card('Footer card', '/footer-card')}</footer>
  </body></html>`}, {url});
  assert.deepEqual(plain(await adapter.latest(1)), [
    {title: 'Forest & River', url: 'https://catalogue.example/series/forest/', cover: 'https://images.example/forest.jpg'},
    {title: 'Sky Trails', url: 'https://catalogue.example/series/sky', cover: 'https://catalogue.example/library/covers/sky.jpg'},
  ]);
  assert.equal(calls.length, 1);
});

test('a same-origin base element and query-only pagination resolve relative to the document', async () => {
  const second = 'https://catalogue.example/catalog/?page=2';
  const {adapter} = fixture({
    [HOME]: '<html><head><base href="/catalog/"></head><body>' + card('First', 'first') + '<a rel="next" href="?page=2">Next</a></body></html>',
    [second]: card('Second', './second', '../images/second.jpg'),
  });
  assert.equal((await adapter.latest(1))[0].url, 'https://catalogue.example/catalog/first');
  assert.deepEqual(plain(await adapter.latest(2)), [{title: 'Second', url: 'https://catalogue.example/catalog/second', cover: 'https://catalogue.example/images/second.jpg'}]);
});

test('an HTTP source recognizes same-host HTTPS cards, forms, and next pages after a safe upgrade', async () => {
  const url = 'http://catalogue.example/library/';
  const second = 'https://catalogue.example/library/?page=2';
  const results = 'https://catalogue.example/search?q=river';
  const detail = 'https://catalogue.example/series/river';
  const {adapter, calls} = fixture({
    [url]: card('River Film', detail) +
      '<form action="https://catalogue.example:443/search" method="get"><input type="search" name="q"></form>' +
      '<a rel="next" href="https://catalogue.example/library/?page=2">Next</a>',
    [second]: card('Mountain Film', '/series/mountain') + '<a rel="next" href="http://catalogue.example/library/?page=3">Next</a>',
    [results]: card('River Film', detail),
    [detail]: '<h1>River Film</h1><video controls><source src="https://cdn.example/river.mp4"></video>',
  }, {url});
  assert.equal((await adapter.latest(1))[0].url, detail);
  assert.equal((await adapter.latest(2))[0].url, 'https://catalogue.example/series/mountain');
  assert.deepEqual(plain(await adapter.latest(3)), [], 'secure pagination does not downgrade to HTTP');
  assert.equal((await adapter.search('river', 1))[0].url, detail);
  assert.equal((await adapter.detail(detail)).episodes[0].urls[0].url, detail);
  assert.equal((await adapter.watch(detail)).url, 'https://cdn.example/river.mp4');
  assert.deepEqual(calls, [url, second, results, detail]);
});

test('safe upgrades do not permit HTTP downgrades, changed hosts, or incompatible ports', async () => {
  const cases = [
    ['https://catalogue.example/library/', 'http://catalogue.example/series/one'],
    ['http://catalogue.example/library/', 'https://catalogue.example:8443/series/one'],
    ['http://catalogue.example:8080/library/', 'https://catalogue.example/series/one'],
    ['http://catalogue.example:8080/library/', 'https://catalogue.example:8080/series/one'],
    ['http://catalogue.example/library/', 'https://other.example/series/one'],
  ];
  for (const [url, forbidden] of cases) {
    const {adapter, calls} = fixture({[url]: card('Allowed Film', './film') + card('Forbidden Film', forbidden) +
      '<form action="' + forbidden + '"><input name="q"></form><a rel="next" href="' + forbidden + '">Next</a>'}, {url});
    assert.equal((await adapter.latest(1)).map(row => row.title).join(','), 'Allowed Film');
    assert.deepEqual(plain(await adapter.latest(2)), []);
    assert.equal((await adapter.search('allowed', 1))[0].title, 'Allowed Film');
    await assert.rejects(adapter.detail(forbidden), /Only public pages/);
    assert.deepEqual(calls, [url]);
  }
});

test('ignores a cross-origin base, fragment anchors, login links, hidden cards, and tracker links', async () => {
  const {adapter} = fixture({[HOME]: '<base href="https://elsewhere.example/">' +
    card('Visible film', './visible') + card('Fragment', '#panel') +
    card('Site logo', '/') + card('Genre navigation', '/category/nature') +
    card('Login', '/login?next=video') + card('Tracker', '/click?id=1') +
    '<div hidden>' + card('Hidden film', './hidden') + '</div>' +
    '<div style="display: none">' + card('Invisible film', './invisible') + '</div>'});
  assert.deepEqual((await adapter.latest(1)).map(row => row.title).join(','), 'Visible film');
});

test('HTML detail metadata uses an observed poster and synopsis when structured metadata is absent', async () => {
  const detail = 'https://catalogue.example/series/hills/';
  const {adapter} = fixture({[detail]: '<h1>Hill Stories</h1><div class="poster"><img data-src="covers/hills.jpg"></div>' +
    '<section class="synopsis"><p>A public collection of stories from the hills.</p></section>' +
    '<div class="episodes"><a href="episodes/pilot"><img alt="Episode 1: Pilot" src="pilot.jpg"></a></div>'});
  const result = await adapter.detail(detail);
  assert.equal(result.cover, detail + 'covers/hills.jpg');
  assert.equal(result.desc, 'A public collection of stories from the hills.');
  assert.equal(result.episodes[0].urls[0].name, 'Episode 1: Pilot');
});

test('never fabricates a host item from an empty or metadata-only homepage', async () => {
  for (const html of [
    '<html><head><title>Public Catalogue</title></head><body></body></html>',
    '<meta property="og:title" content="Public Catalogue"><meta property="og:image" content="/logo.jpg"><h1>Welcome</h1><nav><a href="/login">Login</a></nav>',
    '<html><head><title>Public Catalogue</title></head><body><div id="root"></div><script>window.catalogue = [];</script></body></html>',
    '<script type="application/ld+json">{"@type":"WebSite","name":"Public Catalogue","url":"https://catalogue.example/library/"}</script>',
    '<h1>Public Catalogue</h1><div class="advertisement"><script type="application/ld+json">{"@type":"VideoObject","name":"An advert","contentUrl":"https://media.example/ad.mp4"}</script></div>',
  ]) {
    const {adapter} = fixture({[HOME]: html});
    assert.deepEqual(plain(await adapter.latest(1)), []);
    await assert.rejects(adapter.watch(HOME), /No public video/);
  }
});

test('rejects browser challenges, non-HTML responses, and oversized bodies with clear errors', async () => {
  const cases = [
    ['<title>Just a moment...</title><form id="challenge-form"></form>', /browser challenge/],
    [{catalogue: []}, /supported public HTML/],
    ['<html>' + 'x'.repeat(1200001) + '</html>', /supported public HTML/],
  ];
  for (const [html, message] of cases) {
    const {adapter} = fixture({[HOME]: html});
    await assert.rejects(adapter.latest(1), message);
  }
});

test('reads JSON-LD ItemList and ignores unrelated metadata, malformed JSON, and executable scripts', async () => {
  const json = {'@graph': [
    {'@type': 'WebSite', name: 'A site name', url: HOME},
    {'@type': 'https://schema.org/ItemList', itemListElement: [
      {'@type': 'ListItem', position: 1, item: {'@type': 'TVSeries', name: 'River Notes', url: '../series/river', image: {url: '//images.example/river.jpg'}}},
      {'@type': 'ListItem', name: 'Mountain Notes', url: '/series/mountain', image: ['/covers/mountain.jpg']},
      {'@type': 'ListItem', name: 'River duplicate', url: '../series/river#duplicate'},
      {'@type': 'ListItem', name: 'External entry', url: 'https://elsewhere.example/series/a'},
      {'@type': 'ListItem', name: 'Account card', url: '/account'},
      {'@type': 'ListItem', url: '/untitled'},
    ]},
  ]};
  const {adapter} = fixture({[HOME]: `<script>throw new Error('Remote JS must never execute')</script>
    <script type="application/ld+json">invalid JSON</script>
    <script type="application/ld+json">${JSON.stringify(json)}</script>`});
  assert.deepEqual(plain(await adapter.latest(1)), [
    {title: 'River Notes', url: 'https://catalogue.example/series/river', cover: 'https://images.example/river.jpg'},
    {title: 'Mountain Notes', url: 'https://catalogue.example/series/mountain', cover: 'https://catalogue.example/covers/mountain.jpg'},
  ]);
});

test('series detail extracts real episode anchors, synopsis, cover, and correct relative URLs', async () => {
  const detail = 'https://catalogue.example/series/forest/';
  const first = 'https://catalogue.example/series/forest/episode-1';
  const second = 'https://catalogue.example/series/watch/forest-2?lang=en&part=2';
  const {adapter} = fixture({[HOME]: card('Forest Stories', detail), [detail]: `
    <h1>Forest Stories</h1><meta property="og:image" content="/covers/forest.jpg">
    <meta name="description" content="A journey through forests &amp; rivers.">
    <div class="episode-list">
      <a href="./episode-1">Episode 1: Arrival</a>
      <a href="../watch/forest-2?lang=en&amp;part=2"><img src="thumbs/two.jpg">Episode 2: River</a>
      <a href="./episode-1#duplicate">Episode 1: Arrival</a>
      <a href="https://elsewhere.example/watch/3">Episode 3: External</a>
      <a href="/login">Episode 4: Login</a>
    </div><footer><a href="/watch/footer">Episode 9</a></footer>`,
    [first]: '<h1>Episode 1: Arrival</h1><div id="player"></div>',
  });
  const result = plain(await adapter.detail(detail));
  assert.equal(result.title, 'Forest Stories');
  assert.equal(result.desc, 'A journey through forests & rivers.');
  assert.equal(result.cover, 'https://catalogue.example/covers/forest.jpg');
  assert.deepEqual(result.episodes[0].urls, [
    {name: 'Episode 1: Arrival', url: first},
    {name: 'Episode 2: River', url: second, thumbnail: 'https://catalogue.example/series/forest/thumbs/two.jpg'},
  ]);
  assert.deepEqual(plain(await adapter.watch(first)), {type: 'browser', url: first, headers: {}});
});

test('reads real structured episode URLs without inventing a numbered episode range', async () => {
  const detail = 'https://catalogue.example/series/river/';
  const data = {'@type': 'TVSeries', name: 'River Stories', description: 'A short series.', episode: [
    {'@type': 'TVEpisode', name: 'Episode 2', url: './two'},
    {'@type': 'TVEpisode', name: 'Episode 8', url: './eight', image: '/eight.jpg'},
  ]};
  const {adapter} = fixture({[detail]: `<script type="application/ld+json">${JSON.stringify(data)}</script>`});
  assert.deepEqual(plain((await adapter.detail(detail)).episodes[0].urls), [
    {name: 'Episode 2', url: detail + 'two'},
    {name: 'Episode 8', url: detail + 'eight', thumbnail: 'https://catalogue.example/eight.jpg'},
  ]);
});

test('a real HTML5 player becomes one item and watch returns only its observed media', async () => {
  const {adapter, calls} = fixture({[HOME]: `<h1>River Documentary</h1><video controls poster="../covers/river.jpg">
    <source src="//cdn.example/public/river.m3u8?token=public" type="application/x-mpegURL"></video>`});
  assert.deepEqual(plain(await adapter.latest(1)), [{title: 'River Documentary', url: HOME,
    cover: 'https://catalogue.example/covers/river.jpg', episodeCount: 1}]);
  assert.equal((await adapter.detail(HOME)).episodes[0].urls[0].url, HOME);
  assert.deepEqual(plain(await adapter.watch(HOME)), {type: 'hls', url: 'https://cdn.example/public/river.m3u8?token=public', headers: {Referer: HOME}});
  assert.equal(calls.length, 1, 'list/detail/watch share a bounded short-lived HTML cache');
});

test('a public iframe player has browser fallback, while adverts and decorative video do not', async () => {
  const {adapter} = fixture({[HOME]: '<h1>Mountain Documentary</h1><iframe src="//player.example/embed/42" allowfullscreen></iframe>'});
  assert.equal((await adapter.latest(1)).length, 1);
  assert.equal((await adapter.detail(HOME)).episodes[0].urls.length, 1);
  assert.deepEqual(plain(await adapter.watch(HOME)), {type: 'browser', url: HOME, headers: {}});
  assert.equal(await adapter.downloadEpisode(HOME), null);
  for (const html of [
    '<h1>Public Catalogue</h1><div class="advertisement"><iframe src="https://ad.example/embed/42" allowfullscreen></iframe></div>',
    '<h1>Public Catalogue</h1><video autoplay muted loop src="/background.mp4"></video>',
    '<h1>Public Catalogue</h1><iframe src="https://maps.example/widget" title="Map"></iframe>',
  ]) {
    const other = fixture({[HOME]: html}).adapter;
    assert.deepEqual(plain(await other.latest(1)), []);
    await assert.rejects(other.watch(HOME), /No public video/);
  }
});

test('VideoObject contentUrl supplies observed media, and no arbitrary script URL is extracted', async () => {
  const data = {'@type': 'VideoObject', name: 'Ocean Notes', thumbnailUrl: '/ocean.jpg', contentUrl: '//cdn.example/ocean.mp4'};
  const {adapter} = fixture({[HOME]: `<script type="application/ld+json">${JSON.stringify(data)}</script><script>player({src:'https://unobserved.example/bait.mp4'})</script>`});
  assert.equal((await adapter.latest(1))[0].title, 'Ocean Notes');
  assert.equal((await adapter.watch(HOME)).url, 'https://cdn.example/ocean.mp4');
  const scripted = fixture({[HOME]: '<h1>Unrendered player</h1><script>player({src:"https://unobserved.example/bait.mp4"})</script>'}).adapter;
  assert.deepEqual(plain(await scripted.latest(1)), []);
  await assert.rejects(scripted.watch(HOME), /No public video/);
});

test('direct MP4 and HLS sources are legitimate items and never fetch binary data as HTML', async () => {
  for (const [url, type] of [['https://media.example/public/river.mp4?token=public', 'mp4'], ['https://media.example/public/river.m3u8', 'hls']]) {
    const {adapter, calls} = fixture({}, {url, name: 'River Film'});
    assert.equal((await adapter.latest(1))[0].url, url);
    assert.equal((await adapter.detail(url)).episodes[0].urls[0].url, url);
    assert.equal((await adapter.watch(url)).type, type);
    assert.equal((await adapter.search('River', 1)).length, 1);
    assert.deepEqual(plain(await adapter.latest(2)), []);
    assert.equal(calls.length, 0);
  }
});

test('pagination follows observed next links, deduplicates pages, and stops loops or cross-origin URLs', async () => {
  const second = HOME + '?page=2';
  const {adapter, calls} = fixture({
    [HOME]: card('First Film', '/film/first') + '<a rel="next" href="?page=2">Next</a>',
    [second]: card('First duplicate', '/film/first#copy') + card('Second Film', '/film/second') + '<a rel="next" href="' + HOME + '">Next</a>',
  });
  assert.equal((await adapter.latest(2)).map(row => row.title).join(','), 'Second Film');
  assert.deepEqual(plain(await adapter.latest(4)), []);
  assert.deepEqual(calls, [HOME, second]);
  const crossOrigin = fixture({[HOME]: card('First Film', '/film/first') + '<a rel="next" href="https://elsewhere.example/?page=2">Next</a>'});
  assert.deepEqual(plain(await crossOrigin.adapter.latest(2)), []);
  assert.equal(crossOrigin.calls.length, 1);
});

test('fallback search filters a bounded observed catalogue and never guesses a search endpoint', async () => {
  const pages = {};
  for (let number = 1; number <= 4; number++) {
    const url = number === 1 ? HOME : HOME + '?page=' + number;
    pages[url] = card(number === 3 ? 'River Journey' : 'Mountain ' + number, '/film/' + number) +
      '<a rel="next" href="?page=' + (number + 1) + '">Next</a>';
  }
  const {adapter, calls} = fixture(pages);
  assert.equal((await adapter.search('river journey', 1)).map(row => row.title).join(','), 'River Journey');
  assert.deepEqual(calls, [HOME, HOME + '?page=2', HOME + '?page=3', HOME + '?page=4']);
  assert.deepEqual(plain(await adapter.latest(5)), []);
  assert.equal(calls.length, 4);
});

test('search uses only the observed public GET form and follows real result pagination', async () => {
  const results = 'https://catalogue.example/search?view=grid&kind=film&q=forest%20river';
  const second = 'https://catalogue.example/search?view=grid&kind=film&q=forest%20river&page=2';
  const {adapter, calls} = fixture({
    [HOME]: `<form action="/login"><input name="q"><input type="password" name="password"></form>
      <form method="get" role="search" action="/search?view=grid"><input type="search" name="q">
      <input type="hidden" name="kind" value="film"><input type="hidden" name="csrf_token" value="never-send"></form>` + card('Initial Film', '/film/initial'),
    [results]: card('Forest River 1', '/film/forest-1') + '<a rel="next" href="?view=grid&amp;kind=film&amp;q=forest%20river&amp;page=2">Next</a>',
    [second]: card('Forest River 2', '/film/forest-2'),
  });
  assert.equal((await adapter.search('forest river', 2))[0].title, 'Forest River 2');
  assert.deepEqual(calls, [HOME, results, second]);
});

test('unsafe or cross-origin search forms fall back to local filtering', async () => {
  const {adapter, calls} = fixture({[HOME]: '<form action="https://elsewhere.example/search"><input name="q"></form>' +
    '<form method="post" action="/search"><input name="q"></form>' +
    '<form action="/account"><input name="q"></form>' + card('River Film', '/film/river')});
  assert.equal((await adapter.search('river', 1))[0].title, 'River Film');
  assert.deepEqual(calls, [HOME]);
});

test('uses an observed JSON-LD SearchAction or explicit search link, with encoded user text', async () => {
  const results = 'https://catalogue.example/find?q=river%20%26%20forest';
  for (const declaration of [
    '<script type="application/ld+json">' + JSON.stringify({'@type': 'WebSite', potentialAction: {'@type': 'SearchAction', target: '/find?q={search_term_string}'}}) + '</script>',
    '<a rel="search" href="/find?q=">Search</a>',
  ]) {
    const {adapter, calls} = fixture({[HOME]: declaration + card('Initial film', '/film/initial'), [results]: card('River & Forest', '/film/result')});
    assert.equal((await adapter.search('river & forest', 1))[0].title, 'River & Forest');
    assert.deepEqual(calls, [HOME, results]);
  }
});

test('refuses unsafe navigation and media URLs before issuing a request', async () => {
  const {adapter, calls} = fixture({});
  for (const url of ['javascript:alert(1)', 'file:///etc/passwd', 'https://elsewhere.example/watch/1',
    'http://127.0.0.1/video.mp4', 'https://user:secret@catalogue.example/video', 'https://catalogue.example/logout',
    'https://catalogue.example/a%0ab', 'https://catalogue.example/a\\b']) {
    await assert.rejects(adapter.watch(url), /Only public pages/);
  }
  assert.equal(calls.length, 0);
});

test('shares concurrent reads and retries failures instead of caching an empty catalogue', async () => {
  let attempt = 0;
  const {adapter, calls} = fixture({[HOME]: () => {
    attempt++;
    if (attempt === 1) throw Error('network unavailable');
    return card('River Film', '/film/river');
  }});
  await assert.rejects(adapter.latest(1), /network unavailable/);
  const results = await Promise.all([adapter.latest(1), adapter.latest(1)]);
  assert.equal(results[0][0].title, 'River Film');
  assert.equal(results[1][0].title, 'River Film');
  assert.equal(calls.length, 2);
});

test('restores exact CDN episodes from the saved source page in a fresh instance', async () => {
  const media = 'https://cdn.example/river.mp4';
  const detail = 'https://catalogue.example/shows/river';
  const first = fixture({[detail]: '<h1>River</h1><a class="episode" href="' + media + '">Episode 1</a>'});
  const saved = await first.adapter.detail(detail);
  const url = saved.episodes[0].urls[0].url;
  const {adapter, calls} = fixture({});
  adapter.savedEpisodePage = async candidate => candidate === url ? detail : '';
  assert.deepEqual(plain(await adapter.watch(url)), {type: 'mp4', url, headers: {Referer: detail}});
  await assert.rejects(adapter.watch('https://cdn.example/unknown.mp4'), /Only public pages/);
  assert.equal(calls.length, 0);
});

test('local search stops at the requested page and preserves partial matches on later failure', async () => {
  const cards = Array.from({length: 24}, (_, i) => card('River ' + i, '/films/' + i));
  const next = '<a rel="next" href="?page=2">Next</a>';
  for (const count of [24, 3]) {
    const {adapter, calls} = fixture({[HOME]: cards.slice(0, count).join('') + next});
    assert.equal((await adapter.search('river', 1)).length, count);
    assert.equal(calls.length, count === 24 ? 1 : 2);
    await assert.rejects(adapter.search('river', 2), /Unexpected request/);
  }
});

test('Cuevana 3 follows published seasons and keeps partial results in episode order', async () => {
  const url = 'https://cuevana3n.pro/', series = url + 'serie/river';
  const link = (suffix, text = 'Ver') => '<a href="' + series + '/' + suffix + '">' + text + '</a>';
  const {adapter, calls} = fixture({
    [url]: card('River Episodio 2x4', series + '/episodio-2x4') + card('River', series),
    [series]: '<h1>River</h1>' + link('temporada-2') + link('temporada-1') + link('temporada-3')
      + '<a href="/serie/another/temporada-1">Otra</a><a href="https://other.example/serie/river/temporada-8">Salir</a>',
    [series + '/temporada-1']: link('episodio-1x2') + link('episodio-1x1') + link('episodio-1x1')
      + link('episodio-3x1') + '<a href="/serie/another/episodio-1x3">Otro</a>',
    [series + '/temporada-2']: link('episodio-2x4'),
    [series + '/temporada-3']: Error('timeout'),
  }, {url, desktop: true});
  const rows = await adapter.latest(1);
  assert.equal(rows.length, 1);
  assert.equal(rows[0].url, series);
  const detail = await adapter.detail(series);
  assert.deepEqual(plain(detail.episodes.map(g => [g.seasonNumber, ...g.urls.map(e => e.episodeNumber)])),
    [[1, 1, 2], [2, 4]]);
  assert.equal(detail.episodes[0].urls[0].url, series + '/episodio-1x1');
  assert.equal(calls.length, 5);
});

test('Cuevana 3 movies and individual episodes use their own player, not the next title', async () => {
  const url = 'https://cuevana3n.pro/';
  for (const page of [url + 'pelicula/river', url + 'serie/river/episodio-1x1']) {
    const {adapter} = fixture({[page]: '<h1>River</h1><div class="tabs-video"><button class="video-play"></button></div>'
      + '<a href="/serie/other/episodio-2x2">Episodio 2</a>'}, {url, desktop: true});
    const detail = await adapter.detail(page);
    assert.equal(detail.episodes[0].urls[0].url, page);
    assert.equal((await adapter.watch(page)).type, 'browser');
  }
  const page = url + 'pelicula/upcoming';
  const {adapter} = fixture({[page]: '<h1>Upcoming</h1>'}, {url, desktop: true});
  assert.equal((await adapter.detail(page)).episodes.length, 0);
});

test('AnimeFLV follows the matching show only and parses published JSON links, never JS', async () => {
  const url = 'https://animeflv.at/', series = url + 'anime/river/', first = url + 'ver/river-1/';
  const {adapter, calls} = fixture({
    [url]: card('River', first),
    [first]: '<h1>River 1</h1><a href="/anime/other/">Otra</a><a href="/anime/river/">River</a>',
    [series]: String.raw`<h1>River</h1><script>var episodes = [
      [3, 3, "https:\/\/animeflv.at\/ver\/river-3\/", "/c/3.jpg"],
      [2, 2, "https://fake.example/ver/river-2/"], [1, 1, "/ver/river-1/"],
      [4, 4, "/ver/river-4/?url=outside"], [1, 1, "/ver/river-1/"], null
    ]; throw new Error("this script must not run")</script>`,
  }, {url, desktop: true});
  const detail = await adapter.detail((await adapter.latest(1))[0].url);
  assert.equal(detail.title, 'River');
  assert.deepEqual(plain(detail.episodes[0].urls.map(e => e.episodeNumber)), [1, 3]);
  assert.equal(detail.episodes[0].urls[1].thumbnail, url + 'c/3.jpg');
  assert.deepEqual(calls, [url, first, series]);
});

test('AnimeFLV retains the selected episode when its show page is unavailable', async () => {
  const url = 'https://animeflv.at/', page = url + 'ver/river-3/';
  const {adapter} = fixture({
    [page]: '<h1>River 3</h1><div id="video_box"></div><a href="/anime/river/">River</a>' +
      '<a href="/ver/river-2/">Episodio 2</a>',
    [url + 'anime/river/']: Error('unavailable'),
  }, {url, desktop: true});
  const detail = await adapter.detail(page);
  assert.equal(detail.episodes[0].urls[0].url, page);
  assert.equal((await adapter.watch(page)).type, 'browser');
});

test('an episode can fall back from a broken HTML5 source to its other advertised format', async () => {
  const {adapter} = fixture({[HOME]: '<h1>River</h1><video controls>' +
    '<source src="/broken.mp4"><source src="/backup.m3u8"><source src="/backup.m3u8">' +
    '<source src="file:///tmp/video.mp4"></video>'});
  const watch = await adapter.watch(HOME);
  assert.equal(watch.url, 'https://catalogue.example/broken.mp4');
  assert.deepEqual(plain(watch.playbackAlternatives), [{type: 'hls', url: 'https://catalogue.example/backup.m3u8'}]);
});

test('compact page cache shares in-flight reads, evicts by recency and expires safely', async () => {
  const urls = Array.from({length: 11}, (_, i) => HOME + 'page-' + i);
  const pages = Object.fromEntries(urls.map((url, i) =>
    [url, card('Series ' + i, '/series/' + i) + '<script>unusedMarker</script>']));
  const {adapter, calls} = fixture(pages);
  const [first, same] = await Promise.all([adapter._page(urls[0]), adapter._page(urls[0])]);
  assert.equal(first, same);
  assert.equal(calls.length, 1);
  assert.equal(first.nodes, undefined);
  assert.ok(!JSON.stringify(first).includes('unusedMarker'));
  for (const url of urls.slice(1, 10)) await adapter._page(url);
  await adapter._page(urls[0]);
  await adapter._page(urls[10]);
  assert.equal(adapter._cache.size, 10);
  assert.ok(adapter._cache.has(urls[0]));
  assert.ok(!adapter._cache.has(urls[1]));
  for (const time of [0, Date.now() + 60000]) {
    adapter._cache.get(urls[0]).at = time;
    const before = calls.length;
    await adapter._page(urls[0]);
    assert.equal(calls.length, before + 1);
  }
});

test('large page parser errors are retryable and oversized projections are not retained', async () => {
  const {adapter, calls} = fixture({[HOME]: '<!--' + 'x'.repeat(8200) + '-->'});
  adapter.parsePublicPage = async () => { throw Error('parse failed'); };
  await assert.rejects(adapter.latest(1), /parse failed/);
  assert.equal(adapter._pending.size, 0);
  assert.equal(adapter._cache.size, 0);
  adapter.parsePublicPage = async () => JSON.stringify({items: [], extra: 'x'.repeat(1048576)});
  await adapter._page(HOME);
  assert.equal(adapter._cache.size, 0);
  assert.equal(calls.length, 2);
});

// Structural samples, with invented titles and IDs. fixture() loads only the
// generated reader, including for hosts with a dedicated production adapter.
test('AnimeFlex: a scripted landing page without cards cannot be installed', async () => {
  const url = 'https://animeflex.lat/';
  const {adapter, calls} = fixture({[url]: '<title>Library</title><meta property="og:image" content="/logo.png">' +
    '<div id="root"></div><script type="module" src="/app.js"></script>'}, {url});
  assert.deepEqual(plain(await adapter.probeCatalog()), []);
  assert.deepEqual(calls, [url]);
});

test('VSAnime: follow the published directory once, keep distinct cards, reject loading skeletons', async () => {
  const url = 'https://www.vsanime.net/', directory = url + 'search/label/Directorio';
  const row = slug => '<div class="crd"><picture class="crd__image"><a href="/2026/' + slug +
    '.html"><img alt="Imagen" src="/' + slug + '.jpg"></a></picture><div class="crd__body">' +
    '<h3 class="crd__title"><a href="/2026/' + slug + '.html">' + slug + '</a></h3></div></div>';
  const skeleton = '<h1>Series</h1><li data-episodes-count="12">12</li><div class="eps-list"><div class="skel-chapter"></div></div>';
  const {adapter, calls} = fixture({
    [url]: '<nav><a href="https://elsewhere.example/list">Directorio</a><a href="/search/label/Directorio">Directorio</a></nav>' +
      '<template>' + row('template') + '</template>',
    [directory]: row('Forest') + row('River') + '<div class="blog-pager"><a href="?p=2">Ver más animes</a></div>',
    [directory + '?p=2']: row('Snow'),
    [url + '2026/Forest.html']: skeleton, [url + '2026/River.html']: skeleton,
  }, {url});
  await assert.rejects(adapter.probeCatalog(), /ERI_NO_PUBLIC_EPISODES/);
  assert.deepEqual(calls, [url, directory, url + '2026/Forest.html', url + '2026/River.html']);
  assert.deepEqual(plain((await adapter.latest(1)).map(t => t.title)), ['Forest', 'River']);
  assert.equal((await adapter.latest(2))[0].title, 'Snow');
  assert.equal((await adapter.search('river', 1))[0].cover, url + 'River.jpg');
});

test('AniWatch: watch buttons, recommended series and genre links are not an episode list', async () => {
  const url = 'https://aniwatchtv.ws/home', series = 'https://aniwatchtv.ws/river-42';
  const {adapter, calls} = fixture({
    [url]: card('River', '/watch/river-42') + card('River', '/river-42') + card('Fantasy', '/genres/fantasy'),
    [series]: '<h2 class="film-name">River</h2><a class="btn-play" href="/watch/river-42?ep=77">Watch now</a>' +
      '<div id="episodes-content"></div><div class="flw-item"><a href="/watch/sky-7">Sky</a></div>' +
      '<section class="recommendations"><a href="/watch/other">Episode 8</a></section>',
  }, {url});
  assert.deepEqual(plain((await adapter.latest(1)).map(t => t.url)), [series]);
  await assert.rejects(adapter.probeCatalog(), /ERI_NO_PUBLIC_EPISODES/);
  assert.deepEqual(calls, [url, series]);
});

test('Anime-JL: keep query filters, skip upcoming shows and accept only the selected series’ literal slugs', async () => {
  const base = 'https://www.anime-jl.net', url = base + '/animes?genre[]=46&order=created';
  const series = base + '/anime/12/river';
  const {adapter, calls} = fixture({
    [url]: card('Soon', '/anime/8/soon') + card('River', series) + card('Third', '/anime/13/third'),
    [base + '/anime/8/soon']: '<h1>Soon</h1><ul id="episodeList"></ul><script>var episodes = [];</script>',
    [series]: '<h1 class="Title-Fch">Ver River online</h1><h1 class="Title">River</h1><ul id="episodeList"></ul>' +
      '<script>var anime_info=["12","River","river","","Anime"]; var episodes = [' +
      '[3,"episodio-3","image.jpg",""],[1,"episodio-1"],[1,"episodio-1"],[4,"episodio-8"],' +
      '[5,"//elsewhere.example/5"],[6,"../delete"],[7,"episodio-7?url=bad"],]; throw Error("never execute");</script>',
    [series + '/episodio-1']: '<h1>River 1</h1>',
  }, {url});
  assert.equal((await adapter.probeCatalog()).length, 3);
  assert.deepEqual(calls, [url, base + '/anime/8/soon', series]);
  const details = await adapter.detail(series);
  assert.equal(details.title, 'River');
  assert.deepEqual(plain(details.episodes[0].urls.map(e => [e.episodeNumber, e.url])),
    [[1, series + '/episodio-1'], [3, series + '/episodio-3']]);
  assert.equal((await adapter.watch(series + '/episodio-1')).type, 'browser');
});

test('unrelated IDs, executable expressions and number-only arrays cannot supply episode links', async () => {
  const series = 'https://catalogue.example/anime/12/river';
  for (const [id, data] of [['11', '[[1,"episode-1"]]'], ['12', '[1,2,3]'], ['12', '[[1,"episode-"+1]]']]) {
    const {adapter} = fixture({[HOME]: card('River', series),
      [series]: '<h1>River</h1><ul id="episodeList"></ul><script>let anime_info=["' + id +
        '","River","river"];const episodes=' + data + ';</script>'});
    await assert.rejects(adapter.probeCatalog(), /ERI_NO_PUBLIC_EPISODES/);
  }
});

test('AnimeD23: ignore taxonomy and comments, order by published numbers and merge shortcut links', async () => {
  const url = 'https://wvw.animed23.com/', series = url + 'anime/river/';
  const item = n => '<li class="asan-episodio-item" data-episodio-numero="' + n + '"><a href="/' + n +
    '/capitulo/river-ep-' + n + '/">Story Sub 2026</a></li>';
  const {adapter} = fixture({
    [url]: card('Action', '/genres/action/') + card('Recent', '/1/capitulo/river-ep-1/#comment') +
      '<a class="catch-up__card" href="/anime/river/"><img src="/pic.jpg"><span>HD</span><strong>River</strong></a>',
    [series]: '<h1>River</h1><section class="asan-episodios"><a href="/1/capitulo/river-ep-1/">Más reciente 1</a>' +
      '<ul>' + item(8) + item(1) + '</ul></section>',
  }, {url});
  assert.deepEqual(plain(await adapter.probeCatalog()), [{title: 'River', url: series, cover: url + 'pic.jpg'}]);
  assert.deepEqual(plain((await adapter.detail(series)).episodes[0].urls.map(e => e.episodeNumber)), [1, 8]);
});

test('Latanime and an unknown mirror: separate the carousel from recent episodes', async () => {
  for (const url of ['https://latanime.org/', 'https://mirror.example/']) {
    const series = url + 'anime/river';
    const {adapter} = fixture({
      [url]: card('Latest', '/ver/sky-episodio-7') + '<div class="carousel-item"><a href="/anime/river">' +
        '<img data-src="/cover.jpg"><span class="span-slider">River</span><p>Long synopsis</p>Ver ahora</a></div>' +
        card('Drama', '/genero/drama') + card('River', series),
      [series]: '<h1>River</h1><a href="/ver/river-episodio-2"><span>River - Capítulo 2</span></a>',
    }, {url});
    assert.deepEqual(plain(await adapter.probeCatalog()), [{title: 'River', url: series, cover: url + 'cover.jpg'}]);
    assert.equal((await adapter.detail(series)).episodes[0].urls[0].url, url + 'ver/river-episodio-2');
  }
});

test('generic import stops after three samples and surfaces transport errors independently', async () => {
  for (const failure of [null, Error('SourcePageException: blocked'), Error('TimeoutException')]) {
    const {adapter, calls} = fixture({
      [HOME]: [1,2,3,4].map(n => card('Show ' + n, '/anime/' + n)).join(''),
      'https://catalogue.example/anime/1': '<h1>Coming soon</h1>',
      'https://catalogue.example/anime/2': failure || '<div id="app"></div>',
      'https://catalogue.example/anime/3': '<h1>Unavailable</h1>',
    });
    await assert.rejects(adapter.probeCatalog(), failure || /ERI_NO_PUBLIC_EPISODES/);
    assert.equal(calls.length, 4);
  }
});

test('generic import accepts individual players, never follows nested directories or redirects off site', async () => {
  const player = fixture({[HOME]: '<h1>Film</h1><video controls src="/movie.mp4"></video>'});
  assert.equal((await player.adapter.probeCatalog())[0].url, HOME);
  assert.deepEqual(player.calls, [HOME]);
  const directory = 'https://catalogue.example/directory';
  const {adapter, calls} = fixture({
    [HOME]: '<a href="/redirect?url=bad">Directorio</a><a href="/directory">Directorio</a>',
    [directory]: '<a href="/another">Catálogo</a>',
  });
  assert.deepEqual(plain(await adapter.probeCatalog()), []);
  assert.deepEqual(calls, [HOME, directory]);
});

test('existing domains: test generic extraction independently of the six bundled readers', async () => {
  const samples = [
    ['animeav1.com', 'media/river', '<a href="/media/river/4">Ver River 4</a>' +
      '<a href="/media/other">Other Episode 0</a>', '/media/river/4'],
    ['animeyt.cc', 'tv/river/', '<article class="episode-card"><a href="/34/anime/river-capitulo-6/">EP 6</a></article>',
      '/34/anime/river-capitulo-6/'],
    ['jkanime.net', 'river/', '<div id="episodes-content"></div><span>Episodios: 12</span>'],
    ['animex.one', 'anime/river-123', '<a aria-disabled="true" href="/watch/river-123-episode-1">Loading...</a>'],
    ['tioanime.com', 'anime/river', '<script>var anime_info=["1","river","River"]; var episodes=[2,1];</script>'],
    ['tiohentai.com', 'hentai/river', '<ul class="episodes-list"></ul><script>var episodes=[3,2,1];</script>'],
  ];
  for (const [domain, path, html, expected] of samples) {
    const url = 'https://' + domain + '/', series = url + path;
    const {adapter, calls} = fixture({
      [url]: '<header><button class="type="button">Menu</button></header>' +
        card('Ep 3 River', '/ver/river-3') + card('River', series),
      [series]: '<h1>River</h1>' + html,
    }, {url});
    assert.deepEqual(plain((await adapter.latest(1)).map(t => t.url)), [series], domain);
    if (expected) {
      assert.equal((await adapter.probeCatalog()).length, 1);
      const detail = await adapter.detail(series);
      assert.deepEqual(plain(detail.episodes[0].urls.map(e => e.url)), ['https://' + domain + expected]);
    } else {
      await assert.rejects(adapter.probeCatalog(), /ERI_NO_PUBLIC_EPISODES/);
    }
    assert.deepEqual(calls, [url, series]);
  }
});

test('generic reader selects microdata on unrelated hosts and verifies the published episodes', async () => {
  for (const host of ['atlas.example', 'library.example']) {
    const url = 'https://' + host + '/directory/';
    const show = 'https://' + host + '/title/orbit';
    const {adapter, calls} = fixture({
      [url]: '<article itemscope itemtype="https://schema.org/TVSeries">' +
        '<meta itemprop="name" content="Orbit"><link itemprop="url" href="/title/orbit">' +
        '<meta itemprop="image" content="/cover.jpg"></article>' +
        '<article itemscope itemtype="https://schema.org/Movie" itemid="https://elsewhere.example/movie">' +
        '<span itemprop="name">Other</span></article>',
      [show]: '<h1>Orbit</h1><div class="episodes"><a href="/episode/1">Episode 1</a></div>',
    }, {url});
    const results = await adapter.probeCatalog();
    assert.deepEqual(plain(results), [{title:'Orbit', url:show, cover:'https://' + host + '/cover.jpg'}]);
    assert.deepEqual(calls, [url, show]);
  }
});

test('numbered series use a consistent route observed on the public listing, even after reopening', async () => {
  const series = 'https://catalogue.example/anime/river';
  const listing = card('River', series) +
    '<ul class="episodes"><li><a href="/watch/moon-12">Moon 12</a></li>' +
    '<li><a href="/watch/sun-1">Sun 1</a></li></ul>';
  const detail = '<h1>River</h1><aside><ul class="episodes-list list-unstyled"></ul></aside>' +
    '<script>var anime_info = ["421","river","River"]; var episodes = [3,1,3,2]; throw Error("never run");</script>';
  const pages = {[HOME]: listing, [series]: detail};
  const {adapter, calls} = fixture(pages);
  assert.equal((await adapter.probeCatalog()).length, 1);
  const rows = (await adapter.detail(series)).episodes[0].urls;
  assert.deepEqual(plain(rows.map(row => [row.episodeNumber, row.url])),
    [1, 2, 3].map(n => [n, 'https://catalogue.example/watch/river-' + n]));
  assert.deepEqual(calls, [HOME, series]);
  const cold = fixture(pages);
  assert.deepEqual(plain((await cold.adapter.detail(series)).episodes[0].urls), plain(rows));
  assert.deepEqual(cold.calls, [series, HOME]);
});

test('numbers alone never choose a player, a foreign domain, another title or a script expression', async () => {
  const series = 'https://catalogue.example/anime/river';
  const first = '<a href="/ver/moon-12">Moon 12</a>';
  const second = '<a href="/ver/sun-9">Sun 9</a>';
  const list = '<ul class="episodes-list"></ul>';
  const data = '<script>var anime_info=["8","river","River"]; var episodes=[2,1];</script>';
  for (const [links, body] of [
    [first, list+data],
    [first+first, list+data],
    [first+second.replace('/ver/', '/play/'), list+data],
    [first+second.replace('Sun 9', 'Sun 8'), list+data],
    [first+second.replace('/ver/', 'https://other.example/ver/'), list+data],
    [first+second, data],
    [first+second, list+data.replace('"river"', '"moon"')],
    [first+second, list+data.replace('[2,1]', '[2,1].map(x => x)')],
    [first+second, list+data.replace('[2,1]', '[2,0]')],
    [first+second, list+data.replace('[2,1]', '[2,99999999]')],
    [first+second, list+data.replace('<script>', '<script src="/unrelated.js">')],
  ]) {
    const {adapter, calls} = fixture({
      [HOME]: card('River', series) + '<section class="episodes">'+links+'</section>',
      [series]: '<h1>River</h1>'+body,
    });
    await assert.rejects(adapter.probeCatalog(), /ERI_NO_PUBLIC_EPISODES/);
    assert.deepEqual(calls, [HOME, series]);
  }
});

test('streamed cards use only published watch links for this title and source in both editions', async () => {
  const series = 'https://catalogue.example/anime/info?id=23&src=a';
  const episode = 'https://catalogue.example/anime/watch?id=23&src=a&ep=1&lang=eng&svr=main';
  const future = 'https://catalogue.example/anime/info?id=89';
  const pages = {
    [HOME]: '<template id="B:1"></template><div hidden id="S:1">' +
      card('Coming Soon', future) + '<template id="P:2"></template></div>' +
      '<div hidden id="S:2"><a href="/anime/info?id=23&amp;src=a"><h2>River</h2></a>' +
      card('Play River', episode) + '<a href="' + episode + '">Watch</a>' +
      '<a href="/anime/watch?id=23&src=b&ep=4">Other source</a>' +
      '<a href="/anime/watch?id=23&ep=2">Other series</a>' +
      '<a href="/anime/watch?id=23&src=a&ep=9&redirect=bad">Redirect</a>' +
      '<a href="https://elsewhere.example/anime/watch?id=23&src=a&ep=7">External</a></div>' +
      '<div hidden id="S:3">' + card('Hidden', '/anime/info?id=43') + '</div>' +
      '<script>$RS("S:2","P:2");$RC("B:1","S:1");$RC("B:3","S:3");throw Error("never run");</script>',
    [series]: '<h1>River</h1><div class="episodes-list">Loading…</div>',
    [future]: '<h1>Coming Soon</h1>',
    [episode]: '<h1>River</h1>',
  };
  for (const desktop of [true, false]) {
    const {adapter, calls} = fixture(pages, {desktop});
    const items = await adapter.probeCatalog();
    assert.deepEqual(plain(items.map(i => i.title)), ['River', 'Coming Soon']);
    assert.deepEqual(calls, [HOME, series]);
    const rows = (await adapter.detail(series)).episodes[0].urls;
    assert.deepEqual(plain(rows.map(r => [r.episodeNumber, r.url])), [[1, episode]]);
    assert.deepEqual(plain((await adapter.detail(future)).episodes), []);
    assert.deepEqual(plain(await adapter.watch(episode)), {type: 'browser', url: episode, headers: {}});
    const cold = fixture(pages, {desktop});
    assert.deepEqual(plain((await cold.adapter.detail(series)).episodes[0].urls), plain(rows));
    assert.deepEqual(cold.calls, [series, HOME]);
  }
});

test('an info page cannot claim a different series and history restores only exact saved episodes', async () => {
  const series = 'https://catalogue.example/anime/info?id=23';
  const watch = 'https://catalogue.example/anime/watch?id=23&ep=2';
  const unrelated = 'https://catalogue.example/anime/watch?id=24&ep=2';
  const pages = {
    [HOME]: card('River', series),
    [series]: '<h1>River</h1><a href="' + watch + '">Play</a>' +
      '<a href="' + unrelated + '">Episode 2</a>',
    [watch]: '<div id="app"></div>',
    [unrelated]: '<div id="app"></div>',
  };
  const {adapter} = fixture(pages);
  const episodes = (await adapter.detail(series)).episodes[0].urls;
  assert.deepEqual(plain(episodes.map(row => row.url)), [watch]);
  const restored = fixture(pages).adapter;
  restored.savedEpisodePage = async url => url === watch ? series : '';
  assert.equal((await restored.watch(watch)).type, 'browser');
  await assert.rejects(restored.watch(unrelated), /No public video/);
  restored.savedEpisodePage = async () => 'https://another.example/series';
  await assert.rejects(restored.watch(unrelated), /No public video/);
});

import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { runInNewContext } from 'node:vm';
import { GET } from './invite/api/profile.js';
import { page } from './invite/lib/page.js';
import { roomCode, lobbyMode, guildTicket, profileName, origin, animeLink } from './invite/links.js';
import { catalogue, record, posterUrl, selection, selectionFor } from './invite/catalog.js';

const code = 'ERI2.' + 'A'.repeat(32);
const source = (await readFile(new URL('./invite/invite.js', import.meta.url), 'utf8')).replace(
  /^(?:import .+?;\s*)+/,
  '',
);
function browser(fragment, deny = false) {
  const elements = new Map();
  function element(id) {
    if (!elements.has(id))
      elements.set(id, {
        value: '',
        hidden: id === 'invite',
        textContent: '',
        removeAttribute(key) {
          delete this[key];
        },
        addEventListener(event, callback) {
          this[event] = callback;
        },
        closest() {
          return element('details');
        },
        select() {
          this.selected = true;
        },
      });
    return elements.get(id);
  }
  const location = { origin, hash: '#' + fragment, search: '' };
  let copied;
  runInNewContext(source, {
    profileName,
    guildTicket,
    handoff() {},
    lobbyMode,
    roomCode,
    origin,
    location,
    document: {
      body: { dataset: { kind: 'room' } },
      getElementById: element,
      querySelector() {
        return null;
      },
    },
    window: { addEventListener() {} },
    history: {
      replaceState(_, __, url) {
        assert.equal(url, '/sala');
        location.hash = '';
      },
    },
    navigator: {
      clipboard: {
        async writeText(value) {
          if (deny) throw Error();
          copied = value;
        },
      },
    },
  });
  return { location, element, copied: () => copied };
}
test('rooms use a browser-only fragment, a direct desktop link and manual share', async () => {
  const { location, element, copied } = browser(code);
  assert.equal(location.hash, '');
  assert.equal(element('open').href, 'sameeri://sala/' + code);
  assert.equal(element('code').value, code);
  assert.equal(element('entry').hidden, true);
  assert.equal(copied(), undefined);
  await element('copy').click();
  assert.equal(copied(), origin + '/sala#' + code);
  const html = page('room');
  assert.match(html, /og:image/);
  assert.doesNotMatch(html, new RegExp(code));
  const { element: blocked } = browser(code, true);
  await blocked('copy').click();
  assert.equal(blocked('code').selected, true);
  assert.equal(blocked('details').open, true);
});
test('legacy links and Discord messages work without accepting foreign domains', () => {
  const { element } = browser('bad');
  assert.equal(element('invite').hidden, true);
  for (const raw of ['https://foreign.org/#' + code, 'Eri Watch Party · ' + origin + '/#' + code]) {
    element('input').value = raw;
    element('entry').submit({ preventDefault() {} });
    assert.equal(element('invite').hidden, raw.startsWith('https'));
  }
  for (const raw of [
    origin + '/#' + code,
    origin + '/sala#' + code,
    code,
    'sameeri://sala/' + code,
  ])
    assert.equal(roomCode(raw), code);
  for (const raw of [
    'ERI1.' + code,
    '//bad.org/#' + code,
    origin + '/sala?token=' + code,
    code + 'x',
    code + '?token',
  ])
    assert.equal(roomCode(raw), null);
});
test('friendly pages have private, static social previews and never look up members', async () => {
  assert.equal(profileName(' @Hoshi_7 '), 'hoshi_7');
  assert.equal(profileName(origin + '/u/luna_9'), 'luna_9');
  assert.equal(profileName('012345abc123'), '012345ABC123');
  for (const raw of [
    'ab',
    'a'.repeat(25),
    '../root',
    'javascript:open',
    'http://foreign.org/u/mika',
    'mika?token=1',
  ])
    assert.equal(profileName(raw), null);
  const good = GET(new Request(origin + '/u/Hoshi_7?alias=other'));
  assert.equal(good.status, 200);
  const html = await good.text();
  assert.match(html, /og:title" content="Añade a @hoshi_7 en Eri/);
  assert.match(html, /sameeri:\/\/u\/hoshi_7/);
  assert.doesNotMatch(html, /supabase|token=|other/);
  const bad = GET(new Request(origin + '/api/profile?alias=%22%3E%3Cscript%3Ealert%281%29'));
  assert.equal(bad.status, 404);
  assert.doesNotMatch(await bad.text(), /alert\(1\)/);
});
test('desktop anime links stay inside the URI budget and exclude executable input', () => {
  assert.equal(animeLink(124, 'Violet Evergarden'), 'sameeri://anime/124?q=Violet%20Evergarden');
  assert.equal(animeLink(0, 'Invalid'), null);
  assert.equal(animeLink(20, 'file:///path'), null);
  assert.ok(animeLink(1, '海'.repeat(200)).length <= 620);
  assert.equal(
    posterUrl('https://s4.anilist.co.evil.example/file/anilistcdn/media/anime/cover/large/bad.jpg'),
    null,
  );
  assert.equal(record({ id: 1, isAdult: true, title: { romaji: 'Hidden' } }), null);
  assert.equal(record({ id: 1, title: { romaji: 'Unknown' } }), null);
  assert.ok(selection.length >= 10 && selection.every((x) => x.cover));
  assert.ok(selectionFor({ term: 'Frieren' }).some((v) => v.id === 154587));
});
test('bookmark ordering, public list and catalogue queries filter safely without user credentials', async () => {
  const seen = [];
  const row = (id, isAdult = false) => ({ id, isAdult, title: { romaji: 'Anime ' + id } });
  const mock = async (url, options) => {
    assert.equal(url, 'https://graphql.anilist.co/');
    assert.equal(options.credentials, 'omit');
    assert.equal(options.referrerPolicy, 'no-referrer');
    const payload = JSON.parse(options.body);
    seen.push(payload);
    return Response.json({
      data: {
        Page: {
          media: [row(1), row(2, true), row(3)],
          mediaList: [{ media: row(2, true) }, { media: row(1) }],
        },
      },
    });
  };
  const request = (options) => catalogue(options, undefined, mock);
  const saved = await request({ section: 'saved', ids: [3, 1] });
  assert.deepEqual(
    saved.items.map((x) => x.id),
    [3, 1],
  );
  const list = await request({ section: 'public', user: 'some_name', filter: 'CURRENT' });
  assert.equal(list.items.length, 1);
  assert.equal(seen[1].variables.user, 'some_name');
  assert.ok(!seen[1].query.includes('some_name'));
  await request({ section: 'movies', term: 'film', genre: 'Action' });
  assert.equal(seen[2].variables.format, 'MOVIE');
  assert.equal(seen[2].variables.genre, 'Action');
  assert.equal(seen[2].variables.search, 'film');
  await assert.rejects(
    catalogue({ section: 'trending' }, undefined, async () => new Response('', { status: 429 })),
    /rate/,
  );
});

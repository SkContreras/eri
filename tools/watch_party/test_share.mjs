import assert from 'node:assert/strict';
import test from 'node:test';
import { createAnimeLookup } from './invite/lib/anime_preview.js';

const calls = [];
const cover = 'https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/bx148969-abc.jpg';
const row = (id) => ({
  id, isAdult: false, title: { romaji: 'Kubo-san & "Mob"', english: 'Kubo' },
  seasonYear: 2023, format: 'TV', episodes: 12, genres: ['Comedy', 'Romance'],
  coverImage: { extraLarge: cover },
});
const result = (...media) => Response.json({data: {Page: {media}}});
// The production module captures its transport at import time.
const original = globalThis.fetch;
globalThis.fetch = async (url, options) => {
  calls.push({url, options});
  const [id] = JSON.parse(options.body).variables.ids;
  if (id === 73801) throw new DOMException('timeout', 'TimeoutError');
  if (id === 73802) return result({...row(id), isAdult: true});
  if (id === 73803) return result(row(id + 1));
  if (id === 73804) return result({...row(id), coverImage: {large: 'https://example.org/x.png'}});
  return result(row(id));
};
const { GET } = await import('./invite/api/share.js');
globalThis.fetch = original;

const open=path=>GET(new Request('https://eri-watch-party.vercel.app'+path));
test('web hand-off supports titles, episodes and posts with no automatic launch',async()=>{
  for(const [path,url] of [
    ['/post/2','sameeri://post/2'],
    ['/anime/7?q=A%20B','sameeri://anime/7?q=A%20B'],
    ['/anime/7/3?q=%E6%98%A5','sameeri://anime/7/3?q=%E6%98%A5'],
    ['/api/share?route=anime/7/3&q=X','sameeri://anime/7/3?q=X'],
  ]){
    const r=await open(path);
    assert.equal(r.status,200);
    const page=await r.text();
    assert.ok(page.includes('href="'+url+'"'));
    assert.doesNotMatch(page,/<script|supabase|http-equiv/i);
  }
  assert.doesNotMatch(await (await open('/anime/7?q=%3Cscript%3E')).text(),/<script/i);
  for(const path of ['/post/0','/post/2147483648','/post/3?q=x','/anime/2/0?q=x',
    '/anime/2?q=a&q=b','/anime/2?q=x&cmd=go','/anime/2?q=file%3A%2F%2Ftmp']){
    assert.equal((await open(path)).status,404);
  }
});

test('Vercel rewrites keep the public path authoritative', async () => {
  for (const [path, destination] of [
    ['/post/123?route=post/123&id=123', 'sameeri://post/123'],
    ['/anime/1?q=A&route=anime/1&id=1', 'sameeri://anime/1?q=A'],
    ['/anime/1/2?q=A&route=anime/1/2&id=1&episode=2', 'sameeri://anime/1/2?q=A'],
    ['/post/123?route=post%2F123', 'sameeri://post/123'],
    ['/anime/1?q=A&route=anime/1', 'sameeri://anime/1?q=A'],
    ['/anime/1/2?route=anime/1/2&q=A', 'sameeri://anime/1/2?q=A'],
  ]) {
    const response = await open(path);
    assert.equal(response.status, 200);
    assert.ok((await response.text()).includes('href="' + destination + '"'));
  }
  for (const path of [
    '/post/123?route=post/123&id=124',
    '/post/123?route=post/123&id=123&id=123',
    '/post/123?route=post/123&episode=1',
    '/anime/1/2?q=A&route=anime/1/2&id=1&episode=3',
    '/anime/1/2?q=A&episode=2',
    '/post/123?route=post/124',
    '/post/123?route=post/123&route=post/123',
    '/anime/1/2?q=A&route=anime/1',
    '/api/share?route=post/1&route=post/2',
    '/post/123?route=post/123&cmd=test',
  ]) assert.equal((await open(path)).status, 404);
});

test('Discord gets escaped server-rendered metadata from one public ID, never the caption', async () => {
  const start = calls.length;
  const pages = await Promise.all([
    '/anime/148969?q=Custom',
    '/anime/148969/2?q=Caption&route=anime/148969/2&id=148969&episode=2',
  ].map(async path => (await open(path)).text()));
  assert.equal(calls.length, start + 1);
  const {url, options} = calls.at(-1);
  assert.equal(url, 'https://graphql.anilist.co/');
  assert.equal(options.credentials, 'omit');
  assert.deepEqual(JSON.parse(options.body).variables.ids, [148969]);
  assert.doesNotMatch(options.body, /Custom|Caption|ERI2|sameeri:/);
  for (const html of pages) {
    assert.ok(html.includes('og:title" content="Kubo-san &amp; &quot;Mob&quot;'));
    assert.ok(html.includes('og:image" content="' + cover + '"'));
    assert.match(html, /og:description" content="Serie · 2023 · 12 episodios · Comedia · Romance/);
    assert.doesNotMatch(html, /route=|<script|http-equiv/);
  }
  assert.match(pages[1], /&quot;Mob&quot; · Episodio 2/);
  assert.ok(pages[1].includes('og:url" content="https://eri-watch-party.vercel.app/anime/148969/2?q=Caption"'));
  await open('/anime/148969?q=Other');
  assert.equal(calls.length, start + 1);
});

test('posts and malformed routes never reach the catalogue', async () => {
  const start = calls.length;
  for (const path of ['/post/88', '/anime/88?q=Test&id=99', '/anime/88?q=x&q=y', '/sala#secret']) {
    const html = await (await open(path)).text();
    assert.doesNotMatch(html, /og:|secret/);
  }
  assert.equal(calls.length, start);
});

test('timeout, adult, mismatched or unsafe artwork cannot break opening in Eri', async () => {
  for (const id of [73801, 73802, 73803, 73804]) {
    const r = await open('/anime/' + id + '?q=X');
    assert.equal(r.status, 200);
    const html = await r.text();
    assert.ok(html.includes('href="sameeri://anime/' + id + '?q=X"'));
    assert.match(html, /og:image" content="https:\/\/eri-watch-party.vercel.app\/images\/friends.jpg"/);
    assert.doesNotMatch(html, /example.org|s4\.anilist/);
    if (id !== 73804) assert.doesNotMatch(html, /Kubo-san/);
  }
});

test('an AniList rate limit also pauses requests for other titles', async () => {
  let count = 0, time = 0;
  const lookup = createAnimeLookup(async () => ++count === 1
    ? new Response(null, {status: 429, headers: {'retry-after': '80'}})
    : result(row(73851)), () => time);
  await lookup(73850);
  time = 79000;
  await lookup(73851);
  assert.equal(count, 1);
  time = 81000;
  assert.equal((await lookup(73851)).id, 73851);
  assert.equal(count, 2);
});

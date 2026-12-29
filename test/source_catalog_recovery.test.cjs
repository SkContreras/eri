const assert = require('node:assert/strict');
const test = require('node:test');
const vm = require('node:vm');
const fs = require('node:fs');
const path = require('node:path');

function reader(name, request) {
  const script = fs.readFileSync(path.join(__dirname, '../extensions/', name + '.com.js'), 'utf8');
  const Reader = vm.runInNewContext(script.replace('export default class', 'class Reader') + '\nReader', {
    Extension: class {}, URL,
  });
  return Object.assign(new Reader(), {request});
}

test('AnimeD23 parses large catalogues without the urlsource-only bridge', async () => {
  const source = reader('animed23', async () =>
    '<html>' + ' '.repeat(10000) +
    '<a class="catch-up__card" href="/anime/river/"><img src="/pic.jpg"><strong>River</strong></a></html>');
  source.parsePublicPage = () => assert.fail('unregistered bridge');
  const rows = await source.latest(1);
  assert.equal(rows[0].title, 'River');
  assert.equal(rows[0].url, 'https://wvw.animed23.com/anime/river/');
});

const page = { animes: [{ id: 123, title: 'River' }] };
test('Kotomare joins duplicate calls and retries a transient error just once', async () => {
  let calls = 0;
  const source = reader('kotomare', async () => {
    if (++calls === 1) throw Error('HTTP 503');
    return page;
  });
  const [a, b] = await Promise.all([source.latest(1), source.search(' ', 1)]);
  assert.equal(calls, 2);
  assert.equal(a[0].title, 'River');
  assert.equal(a, b);
  assert.equal((await source.latest(2)).length, 0);
});

test('Kotomare distinguishes the request timer from a navigation cancellation', async () => {
  let calls = 0;
  const source = reader('kotomare', async () => {
    if (++calls === 1) throw Error('DioException [request cancelled]: Request timed out');
    return page;
  });
  assert.equal((await source.latest(1)).length, 1);
  assert.equal(calls, 2);
});

test('Kotomare propagates limits and cancellations without caching failures', async () => {
  for (const error of ['HTTP 429', 'HTTP 403', 'cancelled', 'HTTP 401']) {
    let calls = 0;
    const source = reader('kotomare', async () => {
      if (++calls === 1) throw Error(error);
      return page;
    });
    await assert.rejects(source.latest(1));
    assert.equal(calls, 1);
    assert.equal((await source.latest(1)).length, 1);
  }
});

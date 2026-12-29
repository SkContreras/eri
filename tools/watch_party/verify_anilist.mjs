// Run with the generated site directory, or --live after deploying GitHub Pages.
// Only the real desktop loopback handler spawned by this test gets the fake token.
import { strict as assert } from 'node:assert';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { mkdir } from 'node:fs/promises';
import { createRequire } from 'node:module';
import { join } from 'node:path';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

const { chromium } = createRequire(import.meta.url)('playwright-core');
const root = process.argv[2] || 'build/eri-pages';
const shots = process.env.ERI_ANILIST_SHOTS;
const landing = 'https://skcontreras.github.io/eri/anilist/';
const local = 'http://127.0.0.1:49328/eri/';
const token = 'eyJtb2NrIjoxfQ.ZHVtbXk.c2FtcGxl';
const assets = new Map([
  [landing, 'anilist/index.html'],
  ...['fonts/plus-jakarta-sans.woff2', 'mark.svg', 'images/welcome.webp', 'images/eri.png']
    .map(name => [new URL('../' + name, landing).href, name]),
]);
const browser = await chromium.launch({executablePath: process.env.ERI_CHROMIUM, headless: true});
try {
  const context = await browser.newContext({serviceWorkers: 'block'});
  const errors = [];
  const received = [];
  let pendingState;
  context.on('weberror', event => errors.push(event.error().message));
  await context.route('**/*', async route => {
    const request = route.request();
    const url = request.url().split('#')[0];
    const referrer = request.headers().referer;
    if (assets.has(url) && request.method() === 'GET' && !referrer) {
      if (root === '--live') return route.continue();
      return route.fulfill({path: join(root, assets.get(url))});
    }
    if (pendingState && !referrer) {
      if (url === local + 'anilist' && request.method() === 'GET') {
        received.push('GET');
        return route.continue();
      }
      if (url === local + 'result' && request.method() === 'POST' &&
          request.postData() === new URLSearchParams({state: pendingState, access_token: token}).toString()) {
        received.push('POST');
        return route.continue();
      }
    }
    errors.push('Unexpected request, referrer or payload on ' + new URL(url).pathname);
    return route.abort();
  });

  async function load(fragment = '', width = 1440, height = 850) {
    const page = await context.newPage();
    await page.setViewportSize({width, height});
    const response = await page.goto(landing + fragment, {waitUntil: 'domcontentloaded'});
    assert.equal(response.status(), 200);
    assert.ok(page.url() === landing, 'The page must clear the fragment');
    assert.ok(!(await page.locator('body').innerText()).includes(token));
    return page;
  }

  async function preview(page, name) {
    await page.evaluate(() => document.fonts.ready);
    assert.ok(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth &&
      document.fonts.check('800 16px Jakarta') && [...document.images].every(img => img.naturalWidth > 0)));
    if (shots) {
      await mkdir(shots, {recursive: true});
      await page.screenshot({path: join(shots, name + '.png'), fullPage: true});
    }
  }

  for (const [name, width, height] of [['desktop', 1440, 850], ['mobile', 390, 844], ['narrow', 320, 640]]) {
    const page = await load('', width, height);
    assert.equal(await page.locator('#open').getAttribute('href'), 'sameeri://accounts/anilist');
    await page.waitForLoadState();
    await preview(page, name);
    await page.close();
  }

  const state = 'mock'.repeat(8);
  for (const params of [
    'access_token=' + token,
    'state=abc&access_token=' + token,
    'state=' + state + '&access_token=invalid',
    'state=' + state + '&state=' + state + '&access_token=' + token,
    'state=' + state + '&access_token=' + token + '&access_token=' + token,
    'state=' + state + '&access_token=' + token + '&error=access_denied',
  ]) {
    const page = await load('#' + params);
    assert.equal(await page.locator('h1').innerText(), 'Vuelve a intentarlo');
    assert.ok(await page.locator('#next').isHidden());
    await page.close();
  }
  const denied = await load('#error=access_denied&state=' + state);
  assert.equal(await denied.locator('h1').innerText(), 'Acceso cancelado');
  await denied.close();
  assert.deepEqual(errors, []);
  console.log('Direct visits, responsive layout, invalid responses and cancellation OK.');

  const dart = spawn(process.env.ERI_DART || 'dart', [
    fileURLToPath(new URL('./anilist_receiver_test.dart', import.meta.url)),
  ], {stdio: ['ignore', 'pipe', 'inherit']});
  const exited = once(dart, 'exit');
  try {
    const lines = createInterface({input: dart.stdout});
    const ready = await Promise.race([once(lines, 'line'), exited.then(() => [])]);
    assert.match(ready[0] || '', /^[A-Za-z0-9_-]{32}$/, 'Could not start the test receiver');
    pendingState = ready[0];
    const page = await load('#access_token=' + token + '&token_type=Bearer&state=' +
      pendingState + '&redirect_uri=https://example.invalid/');
    assert.equal(await page.locator('h1').innerText(), 'Autorización recibida');
    if (shots) await preview(page, 'return');
    assert.equal((await exited)[0], 0, 'Desktop did not receive the synthetic token');
    assert.deepEqual(errors, []);
    assert.deepEqual(received, ['GET', 'POST']);
    console.log('Automatic handoff to Sameeri Desktop with the original state and a synthetic token OK.');
  } finally {
    if (dart.exitCode === null) dart.kill();
  }
} finally {
  await browser.close();
}

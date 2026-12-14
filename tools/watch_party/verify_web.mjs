// Manual smoke test. Point ERI_WEB_URL at the local or published site.
// Requires playwright-core and a Chromium executable. No accounts are used.
import { createRequire } from 'node:module';
import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { join } from 'node:path';
import { origin } from './invite/links.js';

const { chromium } = createRequire(import.meta.url)('playwright-core');
const site = process.env.ERI_WEB_URL ?? 'http://127.0.0.1:4318';
const browser = await chromium.launch({ headless: true, executablePath: process.env.ERI_CHROMIUM });
const room = 'ERI2.' + randomBytes(24).toString('base64url');
const errors = [];
let leaked = false;
try {
  const context = await browser.newContext({
    locale: 'es-MX',
    reducedMotion: 'reduce',
    permissions: ['clipboard-read', 'clipboard-write'],
  });
  const page = await context.newPage();
  page.setDefaultTimeout(12500);
  page.on('request', (req) => {
    if (req.url().split('#')[0].includes(room) || req.postData()?.includes(room)) leaked = true;
  });
  page.on('pageerror', (err) => errors.push(err.message));
  page.on('console', (entry) => {
    if (entry.type() === 'error' && /Content Security Policy|Refused to/.test(entry.text()))
      errors.push(entry.text().slice(0, 100));
  });
  const $ = (selector) => page.locator(selector);
  const ready = async () => {
    await $('#results[aria-busy=false]').waitFor({ state: 'attached' });
  };
  const goto = async (path) => {
    const response = await page.goto(site + path, { waitUntil: 'domcontentloaded' });
    if (!response && path.startsWith('/sala#')) return; // hash-only navigation
    assert.equal(response.status(), 200);
    assert.equal(await response.headerValue('referrer-policy'), 'no-referrer');
    assert.match(await response.headerValue('content-security-policy'), /frame-ancestors 'none'/);
  };
  await goto('/');
  await ready();
  assert.ok((await $('.card').count()) >= 10);
  await page.evaluate(() => document.fonts.ready);
  for (const width of [1440, 1024, 840, 768, 540, 400, 375, 360, 320]) {
    await page.setViewportSize({ width, height: 820 });
    assert.equal(
      await page.evaluate(() => document.body.scrollWidth),
      width,
      'overflow at ' + width,
    );
    assert.ok(
      await $('.tab').evaluateAll((nodes) =>
        nodes.every((n) => n.scrollWidth <= n.clientWidth + 1),
      ),
      'clipped categories at ' + width,
    );
    if (process.env.ERI_WEB_SCREENSHOTS && [320, 375, 1440].includes(width)) {
      await page.screenshot({
        path: join(process.env.ERI_WEB_SCREENSHOTS, 'catalog-' + width + '.png'),
      });
    }
  }
  await page.setViewportSize({ width: 1280, height: 860 });
  await $('[data-category=picks]').click();
  await ready();
  assert.equal(await $('.card').count(), 12);
  await $('.card-body').first().click();
  assert.match(await $('#anime-title').innerText(), /Frieren/);
  assert.match(await $('#open-episode').getAttribute('href'), /^sameeri:\/\/anime\/154587\?q=/);
  await $('#save').click();
  assert.equal(await $('#save').getAttribute('aria-pressed'), 'true');
  await page.keyboard.press('Escape');
  await $('[data-view=lists]').click();
  await ready();
  await page.reload({ waitUntil: 'domcontentloaded' });
  await ready();
  assert.equal(await $('.card').count(), 1);
  assert.match(await $('.card strong').innerText(), /Frieren/);
  await $('.bookmark').click();
  await $('#empty').waitFor();
  await $('[data-category=public]').click();
  await $('#username').waitFor();
  // Synthetic public list avoids consulting anyone's personal profile.
  await page.route('https://graphql.anilist.co/', (route) => {
    const body = route.request().postDataJSON();
    assert.equal(body.variables.user, 'example_eri');
    return route.fulfill({
      json: {
        data: {
          Page: {
            pageInfo: { hasNextPage: false },
            mediaList: [{ media: { id: 1, isAdult: false, title: { romaji: 'Cowboy Bebop' } } }],
          },
        },
      },
    });
  });
  await $('#username').fill('example_eri');
  await $('#public-list button').click();
  await ready();
  assert.equal(await $('.card strong').innerText(), 'Cowboy Bebop');
  await page.unroute('https://graphql.anilist.co/');
  await $('#q').fill('Frieren');
  await $('#q').press('Enter');
  await ready();
  assert.match(await $('.card strong').first().innerText(), /Frieren/);
  await $('#genre').selectOption('Fantasy');
  await ready();
  assert.ok((await $('.card').count()) > 0);
  await goto('/amigos');
  await $('#input').fill('@Mika_7');
  await $('#entry button').click();
  await page.waitForURL('**/u/mika_7');
  assert.equal(await $('#open').getAttribute('href'), 'sameeri://u/mika_7');
  assert.match(await $('meta[property="og:title"]').getAttribute('content'), /@mika_7/);
  for (const path of ['/sala#', '/#']) {
    await goto(path + room);
    await page.waitForURL(site + '/sala');
    await $('#open').waitFor();
    assert.equal(await $('#open').getAttribute('href'), 'sameeri://sala/' + room);
    await $('#copy').click();
    await page.waitForFunction(() =>
      document.querySelector('#notice')?.textContent.includes('copiada'),
    );
    assert.equal(
      await page.evaluate(() => navigator.clipboard.readText()),
      origin + '/sala#' + room,
    );
  }
  await goto('/sala#ERI2.invalid');
  await $('#input').waitFor();
  await $('#input').fill('https://invalid.example/sala#' + room);
  await $('#entry button').click();
  assert.ok(await $('#invite').isHidden());
  await $('#input').fill(origin + '/sala#' + room);
  await $('#entry button').click();
  assert.equal(await $('#open').getAttribute('href'), 'sameeri://sala/' + room);
  assert.equal(leaked, false, 'Private fragment appeared in an HTTP request');
  assert.deepEqual(errors, []);
  console.log(
    'PASS · 9 widths, discovery, filters, details, saved IDs, public-list fixture, alias, current/legacy invite, CSP and no room secret in requests',
  );
} finally {
  await browser.close();
}

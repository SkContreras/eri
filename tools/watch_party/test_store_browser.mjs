// Run alongside serve_web.mjs or set ERI_WEB_URL to the GitHub Pages project URL.
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { chromium } from 'playwright-core';

const site = (process.env.ERI_WEB_URL ?? 'http://127.0.0.1:4318').replace(/\/$/, '');
const index = JSON.parse(await readFile(new URL('../../index.json', import.meta.url)));
const rows = index.filter(row => [undefined, false, 'false'].includes(row.nsfw));
const base = 'sameeri://extensiones/SkContreras/eri';
const browser = await chromium.launch({ executablePath: process.env.ERI_CHROMIUM });
try {
  const page = await browser.newPage({ permissions: ['clipboard-read', 'clipboard-write'] });
  page.setDefaultTimeout(5000);
  const errors = [];
  page.on('pageerror', error => errors.push(error.message));
  page.on('console', entry => {
    if (entry.type() === 'error' && /Content Security Policy|Refused to/.test(entry.text())) errors.push(entry.text());
  });
  await page.route('https://graphql.anilist.co/**', route => route.abort());
  await page.goto(site + '/');
  await page.locator('nav a', { hasText: 'Extensiones' }).click();
  await page.locator('a.store-link').click();
  await page.waitForLoadState('load');
  await page.evaluate(() => document.fonts.ready);
  const cards = page.locator('.extension');
  assert.equal(await cards.count(), rows.length);
  assert.equal(await page.locator('.repo-actions a').getAttribute('href'), base);
  for (const row of rows) {
    const card = page.locator('[data-id="' + row.package + '"]');
    assert.equal(await card.locator('.add').getAttribute('href'), [base, row.package, row.sha256].join('/'));
    assert.equal(await card.locator('.copy').getAttribute('data-url'), row.url);
    assert.ok(await card.locator('img').evaluate(image => image.naturalWidth > 0));
  }
  for (const width of [1440, 1280, 1024, 980, 840, 768, 540, 400, 375, 360, 320]) {
    await page.setViewportSize({ width, height: 900 });
    assert.equal(await page.evaluate(() => document.body.scrollWidth), width, 'overflow at ' + width);
    if (process.env.ERI_SHOTS && [1280, 375].includes(width)) {
      await page.screenshot({ path: process.env.ERI_SHOTS + '/store-' + width + '.png' });
    }
  }
  const visible = page.locator('.extension:visible');
  await page.locator('.filters [data-type="manga"]').click();
  assert.equal(await visible.count(), rows.filter(row => row.type === 'manga').length);
  await page.fill('#q', 'absent-example');
  assert.equal(await visible.count(), 0);
  await page.click('#empty button');
  await page.fill('#q', rows[0].package.toUpperCase());
  assert.equal(await visible.count(), 1);
  await visible.locator('.copy').click();
  await page.waitForSelector('#notice');
  assert.equal(await page.evaluate(() => navigator.clipboard.readText()), rows[0].url);
  await page.click('#notice button');
  assert.ok(await page.locator('#instructions[open]').count());
  await page.locator('.repo-actions .copy').click();
  await page.waitForSelector('#notice');
  assert.equal(await page.evaluate(() => navigator.clipboard.readText()), 'https://raw.githubusercontent.com/SkContreras/eri/main/index.json');
  await page.locator('nav a', { hasText: 'Extensiones' }).click();
  await page.waitForSelector('.store-link');
  assert.deepEqual(errors, []);
  console.log('OK · ' + page.url() + ' · ' + rows.length + ' extensions, 11 viewports, filters and both clipboard actions');
} finally {
  await browser.close();
}

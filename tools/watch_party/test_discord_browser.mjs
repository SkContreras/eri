// Exercises local Vercel and GitHub Pages builds. No external calls or app launch.
import { strict as assert } from 'node:assert';
import { createRequire } from 'node:module';
import { randomBytes } from 'node:crypto';
import { join } from 'node:path';
import { installer, store, releases } from './invite/links.js';
import { addDiscord } from './invite/lib/discord.js';

const { chromium } = createRequire(import.meta.url)('playwright-core');
const browser = await chromium.launch({ executablePath: process.env.ERI_CHROMIUM });
const base = process.env.ERI_WEB_URL ?? 'http://127.0.0.1:4318/';
const pages = base.endsWith('/eri/');
const url = page => base + page + (pages ? '/' : '');
const context = await browser.newContext({ locale:'es-MX', reducedMotion:'reduce' });
const page = await context.newPage();
const errors = [];
try {
  page.setDefaultTimeout(6000);
  page.on('pageerror',e => errors.push(e.message));
  page.on('console',e => {
    if (/Content Security Policy|Refused to/.test(e.text())) errors.push(e.text().slice(0,110));
  });
  await context.route('**/*', async route => {
    const req = route.request();
    if (new URL(req.url()).origin !== new URL(base).origin ||
        req.url().split('#')[0].includes('ERID1.') || req.postData()?.includes('ERID1.')) {
      errors.push('Unexpected external request or room ID');
      return route.abort();
    }
    return route.continue();
  });
  const href = target => page.locator(target).getAttribute('href');
  const widths = [1440, 1024, 820, 540, 390, 320];
  async function layouts(name) {
    for (const width of widths) {
      await page.setViewportSize({ width, height: 870 });
      await page.evaluate(() => document.fonts.ready);
      assert.equal(await page.evaluate(()=>document.documentElement.scrollWidth),width,name+' overflow at '+width);
      assert.equal(await page.locator('a.button:visible').evaluateAll(items=>
        items.every(x=>x.scrollWidth<=x.clientWidth+1)),true,name+' clipped button at '+width);
      if (process.env.ERI_WEB_SCREENSHOTS && [1440, 390].includes(width)) {
        await page.screenshot({path:join(process.env.ERI_WEB_SCREENSHOTS,name+'-'+width+'.png'),fullPage:true});
      }
    }
  }
  await page.goto(url('instalar'));
  assert.equal(await href('#windows'),installer);
  assert.equal(await href('#store'),store);
  assert.equal(await href('#releases'),releases);
  if (process.env.ERI_DISCORD_READY !== '0') assert.equal(await href('#add-discord'),addDiscord);
  assert.equal(await page.locator('script').count(),0);
  await layouts('instalar');
  for (const [mode,label] of [['R','Solicitar unirse'],['P','Unirme en Eri']]) {
    const code='ERID1.'+mode+'.'+randomBytes(32).toString('base64url');
    await page.goto(url('sala')+'#'+code);
    await page.locator('#open').waitFor();
    await page.waitForURL(url('sala'));
    assert.equal(await href('#open'),'sameeri://sala/'+code);
    assert.ok((await page.locator('#open').textContent()).includes(label));
    assert.equal(await page.locator('#legacy').isVisible(),false);
    assert.equal(await page.locator('a[href*="instalar"]').evaluate(a=>a.href),url('instalar'));
    await layouts('sala-'+mode);
  }
  await page.goto(url('sala')+'#ERID1.R.invalid');
  await page.locator('#entry').waitFor();
  assert.equal(await href('#open'),null);
  assert.equal(page.url(),url('sala'));
  if (!pages) {
    await page.goto(base+'anime/154587/4?q=Sousou%20no%20Frieren');
    assert.equal(await href('.launch'),'sameeri://anime/154587/4?q=Sousou%20no%20Frieren');
    assert.equal(await href('.quiet'),'sameeri://anime/154587?q=Sousou%20no%20Frieren');
    await layouts('episodio');
  }
  assert.deepEqual(errors,[]);
  console.log('PASS · installer, public room, approval, URL cleanup, private fragments and responsive layout',base);
} finally {
  await browser.close();
}

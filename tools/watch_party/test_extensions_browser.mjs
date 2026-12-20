// Run against either static build. All Supabase traffic is intercepted.
import { createRequire } from 'node:module';
import { strict as assert } from 'node:assert';
import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
const { chromium } = createRequire(import.meta.url)('playwright-core');
const browser = await chromium.launch({ executablePath: process.env.ERI_CHROMIUM });
const target = process.env.ERI_EXTENSIONS_URL ?? 'http://127.0.0.1:4318/extensiones';
const context = await browser.newContext({ serviceWorkers:'block' });
const catalog = JSON.parse(await readFile(new URL('../../index.json', import.meta.url)));
const [first, second] = catalog;
const state = {
  status:'ok', revision:4, linked:{anilist:'122', tmdb:'Personal'}, settings:{Language:'es'},
  devices:[first,second].map((item, i) => ({
    platform:i ? 'Windows' : 'Linux', id:String(i).repeat(43), updated:new Date().toISOString(),
    packages:{[item.package]:item.version},
  })),
};
let challenge, logout = false, conflict = false;
const errors = [];
try {
  await context.route('**/*', async route => {
    const req = route.request();
    const url = new URL(req.url());
    if (url.origin === new URL(target).origin) return route.continue();
    try {
      assert.equal(url.origin,'https://dowlhrdalbgfyjymtbmn.supabase.co');
      if (url.pathname === '/auth/v1/authorize') {
        assert.equal(url.searchParams.get('redirect_to'),target);
        assert.equal(url.searchParams.get('code_challenge_method'),'s256');
        assert.equal(url.searchParams.get('provider'),'google');
        challenge = url.searchParams.get('code_challenge');
        return route.fulfill({status:302,headers:{location:target+'?code=test_authorization_code'}});
      }
      const body = req.postDataJSON();
      if (url.pathname === '/auth/v1/token') {
        assert.equal(url.searchParams.get('grant_type'),'pkce');
        assert.equal(body.auth_code,'test_authorization_code');
        assert.equal(createHash('sha256').update(body.code_verifier).digest('base64url'),challenge);
        return route.fulfill({json:{access_token:'test',refresh_token:'refresh',expires_in:3600,
          user:{id:'test',email:'test@example.invalid'},provider_token:'discard-me'}});
      }
      assert.equal(req.headers().authorization,'Bearer test');
      if (url.pathname === '/auth/v1/logout') {
        assert.equal(url.searchParams.get('scope'),'local');
        logout = true;
        return route.fulfill({status:204});
      }
      if (url.pathname==='/rest/v1/rpc/eri_library_state') {
        assert.ok(!body.unlock && !body.payload);
        return route.fulfill({json:{status:'ok',revision:0,appearance:{columns:8,palette:'neon'}}});
      }
      assert.equal(url.pathname,'/rest/v1/rpc/eri_account_state');
      assert.ok(!body.restore && !body.inventory);
      if (body.prefs || body.links) {
        assert.equal(body.expected,state.revision);
        state.revision++;
        if (conflict) {
          conflict = false;
          state.settings.Language = 'fr';
          return route.fulfill({json:{status:'conflict'}});
        }
        Object.assign(state.settings,body.prefs);
        Object.assign(state.linked,body.links);
      }
      return route.fulfill({json:state});
    } catch (error) {
      errors.push(error);
      return route.abort();
    }
  });
  const page = await context.newPage();
  page.setDefaultTimeout(8000);
  page.on('pageerror', error => errors.push(error));
  const cards = page.locator('article');
  const waitForAccount = () => page.waitForSelector('#settings:not([inert]) select');
  await page.goto(target);
  await cards.first().waitFor();
  assert.equal(await cards.count(),catalog.filter(row => String(row.nsfw) !== 'true').length);
  for (const width of [320,375,390,414,760,1112,1440]) {
    await page.setViewportSize({width,height:880});
    assert.equal(await page.evaluate(() => document.documentElement.scrollWidth),width);
  }
  await page.click('#more');
  await page.check('#adult');
  assert.equal(await cards.count(),catalog.length);
  await page.fill('#filter',first.name);
  assert.equal(await cards.count(),1);
  assert.equal(await page.getAttribute('.install','href'),'sameeri://extension/'+first.package+'/'+first.sha256);
  const fileURL = await page.locator('.download').evaluate(link => link.href);
  let unexpected = false;
  const recordDownload = () => { unexpected = true; };
  page.on('download',recordDownload);
  await page.route(fileURL, route => route.fulfill({body:'modified'}));
  await page.click('.download');
  await page.getByText('El archivo no coincide',{exact:false}).waitFor();
  assert.equal(unexpected,false);
  page.off('download',recordDownload);
  await page.unroute(fileURL);
  const [file] = await Promise.all([page.waitForEvent('download'),page.click('.download')]);
  assert.equal(file.suggestedFilename(),first.package+'.js');
  assert.equal(createHash('sha256').update(await readFile(await file.path())).digest('hex'),first.sha256);
  await page.click('#installed');
  await page.click('[data-provider=google]');
  await page.waitForSelector('#machines:not([hidden])');
  assert.equal(page.url(),target);
  await page.waitForSelector('html[data-palette=neon]');
  assert.ok(!await page.evaluate(() => JSON.stringify(sessionStorage).includes('discard-me')));
  await page.click('#installed');
  assert.equal(await cards.count(),1);
  assert.equal(await cards.locator('h2').innerText(),first.name);
  await page.selectOption('#devices',state.devices[1].id);
  assert.equal(await cards.locator('h2').innerText(),second.name);
  await page.click('#account');
  await waitForAccount();
  const language = page.locator('#settings select').first();
  assert.equal(await language.inputValue(),'es');
  await language.selectOption('en');
  await waitForAccount();
  assert.equal(state.settings.Language,'en');
  conflict = true;
  await language.selectOption('es');
  await waitForAccount();
  assert.equal(await language.inputValue(),'fr');
  page.once('dialog', dialog => dialog.accept());
  await page.locator('#connections button').first().click();
  await waitForAccount();
  assert.equal(state.linked.anilist,null);
  assert.equal(await page.getAttribute('#connections a','href'),'sameeri://accounts/anilist');
  await page.click('#logout');
  await page.waitForSelector('#machines',{state:'hidden'});
  await page.waitForLoadState('networkidle');
  assert.ok(logout);
  assert.equal(await page.evaluate(() => sessionStorage.length),0);
  assert.deepEqual(errors,[]);
  console.log('PASS · catalog, filters, package digest, PKCE, two devices, preferences, conflict, unlink and logout',target);
} finally {
  await browser.close();
  for (const error of errors) console.error(error);
}

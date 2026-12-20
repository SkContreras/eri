// Run from the repository root after build_pages.mjs. Supabase and AniList
// are intercepted. Dart produces and checks the encrypted browser fixture.
import {createRequire} from 'node:module';
import {execFileSync} from 'node:child_process';
import assert from 'node:assert/strict';
const {chromium} = createRequire(import.meta.url)('playwright-core');
const root = new URL(process.env.ERI_WEB_URL ?? 'http://127.0.0.1:4318/');
const site = name => new URL(name + (root.pathname==='/'?'':'/'),root).href;
const fixture = 'tools/community/library_fixture.dart';
const {seed,sealed:original} = JSON.parse(execFileSync('dart',[fixture]));
let sealed = original, revision = 1, conflict = true, uploads = 0;
const appearance = {columns:4,palette:'amber',accent:null};
const browser = await chromium.launch({executablePath:process.env.ERI_CHROMIUM});
const errors = [];
try {
  const context = await browser.newContext({serviceWorkers:'block',viewport:{width:1440,height:880}});
  await context.route('**/*', async route => {
    const req = route.request();
    const url = new URL(req.url());
    if (url.origin===root.origin) return route.continue();
    if (url.hostname.endsWith('anilist.co')) return route.abort();
    try {
      assert.equal(url.hostname,'dowlhrdalbgfyjymtbmn.supabase.co');
      if (url.pathname==='/auth/v1/authorize') {
        assert.equal(url.searchParams.get('redirect_to'),site('extensiones'));
        return route.fulfill({status:302,headers:{location:site('extensiones')+'?code=synthetic_code_for_eri'}});
      }
      if (url.pathname==='/auth/v1/token') return route.fulfill({json:{
        access_token:'fake',refresh_token:'synthetic',expires_in:3600,user:{id:'test',email:'test@example.invalid'}}});
      assert.equal(req.headers().authorization,'Bearer fake');
      if (url.pathname==='/auth/v1/logout') return route.fulfill({status:204});
      if (url.pathname==='/rest/v1/rpc/eri_account_state') return route.fulfill({json:{
        status:'ok',revision:0,settings:{},linked:{},devices:[]}});
      assert.equal(url.pathname,'/rest/v1/rpc/eri_library_state');
      const body = req.postDataJSON();
      assert(!req.postData().includes(seed));
      assert(!req.postData().includes('Desde la app'));
      if (body.payload) {
        if (conflict) {
          conflict = false;
          return route.fulfill({json:{status:'conflict'}});
        }
        assert.equal(body.known,revision);
        sealed = body.payload;
        uploads++;
        revision++;
      }
      if (body.style) Object.assign(appearance,body.style);
      return route.fulfill({json:{status:'ok',revision,appearance,
        ...(body.unlock?{seed}:{}),...(body.known!==revision && !body.payload?{sealed}:{})}});
    } catch(error) {errors.push(error);return route.abort();}
  });
  const page = await context.newPage();
  page.setDefaultTimeout(8000);
  page.on('pageerror',e=>errors.push(e));
  page.on('console',m=>{if(m.text().includes('Content Security Policy')) errors.push(m.text());});
  await page.goto(root.href);
  await page.waitForSelector('.bookmark');
  const columns = () => page.locator('#results').evaluate(el=>getComputedStyle(el).gridTemplateColumns.split(' ').length);
  assert.equal(await columns(),6);
  await page.click('#customize');
  for(const n of [4,6,8]){
    await page.click('[data-columns="'+n+'"]');
    assert.equal(await columns(),n);
  }
  await page.click('[data-theme=neon]');
  await page.fill('#accent','#237ad1');
  await page.reload();
  await page.waitForSelector('.card');
  assert.equal(await columns(),8);
  assert.equal(await page.getAttribute('html','data-palette'),'neon');
  assert.equal(await page.locator('html').evaluate(el=>el.style.getPropertyValue('--chosen')),'#237ad1');
  for (const width of [1280,1100,800,540,390,320]) {
    await page.setViewportSize({width,height:800});
    assert.equal(await page.evaluate(()=>document.body.scrollWidth),width);
    const covers = await page.locator('.picture').evaluateAll(nodes=>nodes.map(n=>[n.clientWidth,n.clientHeight]));
    assert(covers.every(([w,h])=>w>120 && Math.abs(w/h-0.71)<.01));
    if(width<=390) assert.equal(await columns(),2);
  }
  await page.setViewportSize({width:1440,height:850});
  await page.click('#customize');
  await page.click('#restore-style');
  await page.keyboard.press('Escape');
  assert.equal(await columns(),6);
  await page.locator('.bookmark').first().click();
  await page.click('[data-view=lists]');
  await page.click('#viewer');
  await page.click('#session-dialog .signin');
  await page.waitForURL(site('listas'));
  await page.waitForFunction(()=>document.querySelectorAll('#results .card').length===2);
  assert.equal(uploads,1);
  assert.equal(await columns(),4);
  assert.equal(await page.getAttribute('html','data-palette'),'amber');
  await page.click('[data-category=history]');
  assert.match(await page.innerText('#results'),/Desde la app/);
  await page.click('[data-category=progress]');
  assert.match(await page.innerText('#results'),/Episodio 2 · 70 %/);
  assert.equal(await page.locator('progress').getAttribute('value'),'70');
  execFileSync('dart',[fixture,'verify'],{input:JSON.stringify({seed,revision,sealed})});
  await page.click('#customize');
  await page.click('[data-columns="8"]');
  await page.click('[data-theme=neutral]');
  await page.keyboard.press('Escape');
  await page.waitForFunction(()=>document.getElementById('style-status').textContent==='Guardado en tu cuenta');
  assert.equal(appearance.columns,8);
  assert.equal(appearance.palette,'neutral');
  await page.reload();
  await page.waitForSelector('.card');
  assert.equal(uploads,1);
  const cache = await page.evaluate(()=>JSON.stringify([localStorage,sessionStorage]));
  assert(!cache.includes(seed) && !cache.includes('Desde la app'));
  await page.click('[data-category=saved]');
  await page.click('.bookmark');
  await page.waitForFunction(()=>document.querySelectorAll('#results .card').length===1);
  assert.equal(uploads,2);
  await page.click('#viewer');
  await page.getByText('Cerrar sesión',{exact:true}).click();
  await page.waitForSelector('#empty');
  assert(!await page.locator('body').innerText().then(s=>s.includes('Desde la app')));
  assert.deepEqual(errors,[]);
  console.log('PASS · Dart ↔ browser, PKCE, retry, bookmarks, history, progress, isolation, responsive themes', root.href);
} finally { if(errors.length) console.error(errors); await browser.close(); }

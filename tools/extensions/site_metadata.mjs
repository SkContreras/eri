// Opt-in public metadata audit. Only report same-site icon paths, feed
// availability and counts. No cookies, page text, media players or saved images.
import {readFile} from 'node:fs/promises';
const sources = JSON.parse(await readFile('index.json','utf8'));
const news = JSON.parse(await readFile('extensions/news.json','utf8'));
const pages = [
  ...sources.map(s => s.package === 'mangadex.org' ? 'https://mangadex.org/' : s.webSite),
  'https://animeyt.cc/', 'https://okamisamatv.com/category/noticias-anime/page/2/',
  ...news.map(s => s.home),
  'https://somoskudasai.com/feed/', 'https://okamisamatv.com/category/noticias-anime/feed/'
];
const allow = new Set(['animeav1.com', 'ww1.animefenix.vip', 'animex.one',
  'hentaila.com','www.1024terabox.com','jkanime.net','katanime.net','mangadex.org',
  'tioanime.com','tiohentai.com','animeyt.cc','okamisamatv.com','somoskudasai.com',
  'ramenparados.com','anmosugoi.com','areajugones.sport.es']);
async function inspect(page) {
  const url = new URL(page);
  if (!allow.has(url.hostname) || url.protocol !== 'https:' || url.username || url.password || url.port) return;
  const label = url.hostname + url.pathname;
  const signal = AbortSignal.timeout(14000);
  try {
    let res = await fetch(url,{redirect:'manual',signal,headers:{'User-Agent':'Sameeri/1.0 (+https://github.com/SkContreras/eri)'}});
    if (res.status === 301 || res.status === 302) {
      const next = new URL(res.headers.get('location'),url);
      if (next.origin === url.origin && !next.username && !next.password)
        res = await fetch(next,{redirect:'manual',signal});
    }
    if (!res.ok) {
      const redirect=res.headers.get('location');
      console.log(label,res.status,redirect ? new URL(redirect,url).hostname : '');
      return;
    }
    let html = '';
    const decoder = new TextDecoder();
    for await (const part of res.body) {
      html += decoder.decode(part, {stream:true});
      if(html.length>1500000) break;
    }
    const icons = [];
    for(const [tag] of html.matchAll(/<link\s[^>]{1,1000}>/gi)){
      const rel = tag.match(/\brel=["']([^"']+)["']/i)?.[1];
      const href = tag.match(/\bhref=["']([^"']+)["']/i)?.[1];
      if (!href || !/^(?:shortcut |apple-touch-)?icon$/i.test(rel)) continue;
      const icon = new URL(href,url);
      if (icon.origin === url.origin && !icon.username && !icon.password && /^\/[\w\/.%-]{1,130}$/.test(icon.pathname)) icons.push(icon.pathname);
    }
    const match = sources.find(e=>new URL(e.webSite).host===url.host || e.package===url.host);
    const configured = match?.icon || news.find(e => e.home === page)?.icon;
    let iconStatus = null;
    if (configured) {
      const icon = new URL(configured, url);
      if (icon.origin === url.origin && !icon.username && !icon.password) {
        const image = await fetch(icon,{redirect:'manual',signal});
        // Inspect only the file signature. Some sites reject HEAD or label ICO
        // files as application/octet-stream. Never save or render an image.
        let signature = '';
        if (image.body) {
          for await (const part of image.body) {
            signature += Buffer.from(part.subarray(0, 8)).toString('hex');
            if (signature.length >= 16) break;
          }
        }
        const type = signature.startsWith('89504e470d0a1a0a') ? 'png' :
          signature.startsWith('00000100') ? 'ico' : 'unknown';
        iconStatus = [image.status, type];
      }
    }
    console.log(label,res.status,JSON.stringify({iconStatus,icons:[...new Set(icons)].slice(0,5),
      items:(html.match(/<item\b/gi)||[]).length, articles:(html.match(/<article\b/gi)||[]).length,
      headings:(html.match(/<h[23]\b/gi)||[]).length,hasNext:/rel=["']next/i.test(html)}));
  }catch(e){console.log(label,e.name);}
}
for(const page of pages) await inspect(page);

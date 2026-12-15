// Opt-in public metadata audit. Only report same-site icon paths, feed
// availability and counts. No cookies, images, page text or media requests.
import {readFile} from 'node:fs/promises';
const sources = JSON.parse(await readFile('index.json','utf8'));
const pages = [
  ...sources.map(s => s.package === 'mangadex.org' ? 'https://mangadex.org/' : s.webSite),
  'https://animeyt.cc/', 'https://somoskudasai.com/page/2/', 'https://okamisamatv.com/category/noticias-anime/page/2/',
  'https://somoskudasai.com/', 'https://okamisamatv.com/category/noticias-anime/',
  'https://somoskudasai.com/feed/', 'https://okamisamatv.com/category/noticias-anime/feed/'
];
const allow = new Set(pages.map(x=>new URL(x).hostname));
async function inspect(page) {
  const url = new URL(page);
  if (url.protocol !== 'https:' || url.username || url.password || url.port) return;
  const label = url.hostname + url.pathname;
  const signal = AbortSignal.timeout(14000);
  try {
    const res = await fetch(url,{redirect:'manual',signal,headers:{'User-Agent':'Sameeri/1.0 (+https://github.com/SkContreras/eri)'}});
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
    if (['somoskudasai.com','okamisamatv.com'].includes(url.hostname)) {
      const sample = html.match(/<article\b[^>]*>[\s\S]*?<\/article>/i)?.[0] || '';
      const structure = [...sample.matchAll(/<(article|div|h[1-5]|time|a|span|img|figure)\b([^>]+)>/gi)]
        .slice(0,18).map(m=>m[1]+'.'+(m[2].match(/class=["']([a-zA-Z0-9 _-]+)["']/i)?.[1]||'').slice(0,35));
      const nav = [...html.matchAll(/href=["'](.*?)["']/gi)].map(m=>m[1])
        .filter(h=>/\/(?:page|pagina)\/2\/?$|[?&]page=2$|\/noticias\/?$/.test(h)&&h.length<100);
      console.log(label, JSON.stringify({structure,nav:[...new Set(nav)].slice(0,3),atom:/<entry\b/i.test(html),rss:/<rss\b/i.test(html)}));
    }
    const icons = [];
    for(const [tag] of html.matchAll(/<link\s[^>]{1,1000}>/gi)){
      const rel = tag.match(/\brel=["']([^"']+)["']/i)?.[1];
      const href = tag.match(/\bhref=["']([^"']+)["']/i)?.[1];
      if (!href || !/^(?:shortcut |apple-touch-)?icon$/i.test(rel)) continue;
      const icon = new URL(href,url);
      if (allow.has(icon.hostname) && icon.hostname===url.hostname && /^\/[\w\/.%-]{1,130}$/.test(icon.pathname)) icons.push(icon.pathname);
    }
    console.log(label,res.status,JSON.stringify({icons:[...new Set(icons)].slice(0,5),
      items:(html.match(/<item\b/gi)||[]).length, articles:(html.match(/<article\b/gi)||[]).length,
      headings:(html.match(/<h[23]\b/gi)||[]).length,hasNext:/rel=["']next/i.test(html)}));
  }catch(e){console.log(label,e.name);}
}
for(const page of pages) await inspect(page);

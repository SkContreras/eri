import { animeLink, releases } from '../links.js';

// An external link is a hand-off only. Never load post content, account info
// or a remote image for a crawler, and never redirect automatically.
export function GET(request) {
  const url = new URL(request.url);
  const route = url.pathname === '/api/share'
    ? '/' + url.searchParams.get('route') : url.pathname;
  const anime = /^\/anime\/([1-9]\d{0,7})(?:\/([1-9]\d{0,4}))?$/.exec(route);
  const post = /^\/post\/([1-9]\d{0,9})$/.exec(route);
  const title = url.searchParams.get('q');
  const link = anime ? animeLink(anime[1],title) : null;
  const valid = [...url.searchParams.keys()].every(k =>
    (k === 'q' && anime && url.searchParams.getAll(k).length === 1) ||
    (k === 'route' && url.pathname === '/api/share' && url.searchParams.getAll(k).length === 1));
  let href = null;
  if (valid && link) {
    href = anime[2] ? link.replace('?q=', '/' + anime[2] + '?q=') : link;
  } else if (valid && post && Number(post[1]) <= 2147483647) {
    href = 'sameeri://post/' + post[1];
  }
  if (href?.length > 620) href = null;
  const heading = !href ? 'Enlace no válido' : post ? 'Publicación de la comunidad'
    : anime[2] ? 'Episodio ' + anime[2] : 'Anime compartido';
  const safe = value => value.replaceAll('&','&amp;').replaceAll('<','&lt;')
    .replaceAll('>','&gt;').replaceAll('"','&quot;');
  const html = `<!doctype html><html lang="es"><head><meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1">
  <meta name="referrer" content="no-referrer"><title>${heading} · Eri</title>
  <link rel="stylesheet" href="/style.css"></head>
  <body class="landing"><header class="shell top"><a class="brand" href="/">
  <img src="/mark.svg" width="43" height="24" alt="">eri</a></header>
  <main class="shell landing-body"><div class="invite-card">
  <img class="invite-hero" src="/images/city.webp" alt=""><section class="invite-info">
  <span class="eyebrow">Comunidad · Eri</span><h1>${heading}</h1>
  ${href ? `<p>${anime ? safe([...title].slice(0,130).join('')) : 'Abre Eri con tu perfil de Comunidad para leer el debate.'}</p>
  <a class="button solid launch" href="${safe(href)}">Abrir en Eri ↗</a>` : ''}
  <p><a class="link" href="${releases}">Descargar Eri</a></p>
  </section></div></main></body></html>`;
  return new Response(html,{status:href?200:404,headers:{'Content-Type':'text/html; charset=utf-8',
    'Cache-Control':'no-store','X-Robots-Tag':'noindex, nofollow','Referrer-Policy':'no-referrer'}});
}

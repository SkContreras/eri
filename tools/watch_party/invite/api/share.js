import { animeLink } from '../links.js';

// An external link is a hand-off only. Never load post content, account info
// or a remote image for a crawler. Only valid marked anime actions from
// Discord include the optional desktop protocol helper.
export function GET(request) {
  const url = new URL(request.url);
  // Vercel can keep the public pathname and append the rewrite parameter.
  // In that case it must describe exactly the same destination.
  const rewritten = url.searchParams.get('route');
  const route = url.pathname === '/api/share' ? '/' + rewritten : url.pathname;
  const anime = /^\/anime\/([1-9]\d{0,7})(?:\/([1-9]\d{0,4}))?$/.exec(route);
  const post = /^\/post\/([1-9]\d{0,9})$/.exec(route);
  const title = url.searchParams.get('q');
  const link = anime ? animeLink(anime[1],title) : null;
  // Path captures are also passed as query parameters on Vercel. Only
  // accept them once, on a rewrite, when they match the parsed path.
  const valid = [...url.searchParams.keys()].every(key => {
    const values = url.searchParams.getAll(key);
    if (values.length !== 1) return false;
    if (key === 'q') return anime !== null;
    if (key === 'abrir') return !!anime && values[0] === '1';
    if (rewritten === null || '/' + rewritten !== route) return false;
    if (key === 'route') return true;
    if (key === 'id') return values[0] === (anime?.[1] ?? post?.[1]);
    if (key === 'episode') return values[0] === anime?.[2];
    return false;
  });
  let href = null;
  if (valid && link) {
    href = anime[2] ? link.replace('?q=', '/' + anime[2] + '?q=') : link;
  } else if (valid && post && Number(post[1]) <= 2147483647) {
    href = 'sameeri://post/' + post[1];
  }
  if (href?.length > 620) href = null;
  const discord = href && anime && url.searchParams.get('abrir') === '1';
  const action = !href || post ? 'Abrir en Eri' : anime[2] ? 'Ver episodio en Eri' : 'Ver anime en Eri';
  const heading = !href ? 'Enlace no válido' : post ? 'Publicación de la comunidad'
    : anime[2] ? 'Episodio ' + anime[2] : 'Anime compartido';
  const safe = value => value.replaceAll('&','&amp;').replaceAll('<','&lt;')
    .replaceAll('>','&gt;').replaceAll('"','&quot;');
  const html = `<!doctype html><html lang="es"><head><meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1">
  <meta name="referrer" content="no-referrer"><title>${heading} · Eri</title>
  <link rel="stylesheet" href="/style.css">
  ${discord ? '<script type="module" src="/handoff.js"></script>' : ''}</head>
  <body class="landing"${discord ? ' data-kind="discord-anime"' : ''}><header class="shell top"><a class="brand" href="/">
  <img src="/mark.svg" width="43" height="24" alt="">eri</a></header>
  <main class="shell landing-body"><div class="invite-card">
  <img class="invite-hero" src="/images/city.webp" alt=""><section class="invite-info">
  <span class="eyebrow">Comunidad · Eri</span><h1>${heading}</h1>
  ${href ? `<p>${anime ? safe([...title].slice(0,130).join('')) : 'Abre Eri con tu perfil de Comunidad para leer el debate.'}</p>
  <div class="hero-actions">
    <a class="button solid launch" href="${safe(href)}">${action} ↗</a>
    ${anime?.[2] ? `<a class="button quiet" href="${safe(link)}">Ver anime</a>` : ''}
  </div>` : ''}
  ${discord ? '<div id="notice" role="status" aria-live="polite"></div>' : ''}
  <p class="small">¿Aún no tienes Eri? <a class="link" href="/instalar" rel="noreferrer">Instalar Eri</a></p>
  </section></div></main></body></html>`;
  return new Response(html,{status:href?200:404,headers:{'Content-Type':'text/html; charset=utf-8',
    'Cache-Control':'no-store','X-Robots-Tag':'noindex, nofollow','Referrer-Policy':'no-referrer'}});
}

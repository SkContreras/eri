import { animeLink, origin } from '../links.js';
import { animeDescription, createAnimeLookup } from '../lib/anime_preview.js';

const lookup = createAnimeLookup();

// Only public anime IDs can trigger a catalogue lookup. Never fetch the
// linked post, account data or a URL supplied by the sender.
export async function GET(request) {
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
  const safe = value => value.replaceAll('&','&amp;').replaceAll('<','&lt;')
    .replaceAll('>','&gt;').replaceAll('"','&quot;');
  const item = href && anime ? await lookup(Number(anime[1])) : null;
  const heading = !href ? 'Enlace no válido' : post ? 'Publicación de la comunidad'
    : safe(item?.search ?? 'Anime compartido') + (anime[2] ? ' · Episodio ' + anime[2] : '');
  const description = safe(animeDescription(item));
  const image = item?.cover ?? item?.banner;
  const meta = href && anime ? `
  <meta property="og:type" content="website">
  <meta property="og:site_name" content="Sameeri">
  <meta property="og:title" content="${heading}">
  <meta property="og:description" content="${description}">
  <meta property="og:url" content="${safe(href.replace('sameeri://', origin + '/'))}">
  <meta property="og:image" content="${safe(image ?? origin + '/images/friends.jpg')}">
  <meta property="og:image:alt" content="${image ? heading : 'Sameeri'}">
  <meta name="theme-color" content="#ef85ac">
  <meta name="twitter:card" content="summary">` : '';
  const html = `<!doctype html><html lang="es"><head><meta charset="utf-8">
  <meta name="viewport" content="width=device-width,initial-scale=1">
  <meta name="referrer" content="no-referrer"><title>${heading} · Eri</title>${meta}
  <link rel="stylesheet" href="/style.css">
  ${discord ? '<script type="module" src="/handoff.js"></script>' : ''}</head>
  <body class="landing"${discord ? ' data-kind="discord-anime"' : ''}><header class="shell top"><a class="brand" href="/">
  <img src="/mark.svg" width="43" height="24" alt="">eri</a></header>
  <main class="shell landing-body"><div class="invite-card">
  <img class="invite-hero${item?.cover ? ' anime-cover' : ''}" src="${safe(image ?? '/images/city.webp')}" alt=""><section class="invite-info">
  <span class="eyebrow">Comunidad · Eri</span><h1>${heading}</h1>
  ${href ? `<p>${item ? description : anime ? safe([...title].slice(0,130).join('')) : 'Abre Eri con tu perfil de Comunidad para leer el debate.'}</p>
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

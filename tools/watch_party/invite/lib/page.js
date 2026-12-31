import { origin, profileName } from '../links.js';
const nameFor = (name) => (/^[A-F0-9]{12}$/.test(name) ? 'este perfil' : '@' + name);
export function page(kind, raw = '') {
  const name = profileName(raw);
  const party = kind === 'room';
  const valid = kind !== 'profile' || name !== null;
  const title = party
    ? 'Te invitaron a ver anime en Eri'
    : name
      ? 'Añade a ' + nameFor(name) + ' en Eri'
      : valid
        ? 'Encuentra a tus amigos en Eri'
        : 'Enlace no válido · Eri';
  const description = party
    ? 'Abre la sala en Eri y sigue el episodio con tus amigos. La reproducción empieza cuando todos están listos.'
    : 'Abre el perfil en Eri para ver sus animes favoritos y enviar una solicitud de amistad.';
  const path = party ? '/sala' : name ? '/u/' + name : '/amigos';
  return `<!doctype html>
<html lang="es">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="robots" content="noindex,nofollow">
  <meta name="theme-color" content="#10101b">
  <meta name="referrer" content="no-referrer">
  <title>${title}</title>
  <meta name="description" content="${description}">
  <meta property="og:type" content="website">
  <meta property="og:locale" content="es_MX">
  <meta property="og:site_name" content="サメeri">
  <meta property="og:title" content="${title}">
  <meta property="og:description" content="${description}">
  <meta property="og:url" content="${origin}${path}">
  <meta property="og:image" content="${origin}/images/${party ? 'invite' : 'friends'}.jpg">
  <meta property="og:image:alt" content="${party ? 'Dos amigos comparten palomitas mientras ven anime al atardecer' : 'Una calle de neón al anochecer'}">
  <meta name="twitter:card" content="summary_large_image">
  <link rel="icon" href="/images/eri.png">
  <link rel="preload" as="font" type="font/woff2" href="/fonts/plus-jakarta-sans.woff2" crossorigin>
  <link rel="stylesheet" href="/style.css">
  <script type="module" src="/invite.js"></script>
</head>
<body class="landing" data-kind="${party ? 'room' : 'friends'}" data-name="${name ?? ''}">
  <header class="shell top">
    <a class="brand" href="/" aria-label="Eri, inicio"><img src="/mark.svg" width="43" height="24" alt="">eri</a>
    <a class="link" href="/">Explorar el catálogo <span aria-hidden="true">↗</span></a>
  </header>
  <main class="shell landing-body">
    <div class="invite-card">
      <img class="invite-hero" src="/images/${party ? 'welcome' : 'city'}.webp" alt="">
      <section class="invite-info">
        <span class="eyebrow"><i></i>${party ? 'Watch Party' : 'Amigos en Eri'}</span>
        <h1 id="title">${party ? 'Una sala para <em>ver anime juntos.</em>' : name ? 'Conecta con <em>' + nameFor(name) + '</em>' : valid ? 'Encuentra a <em>tus amigos.</em>' : 'Enlace de perfil <em>no válido.</em>'}</h1>
        <p id="intro">${party ? 'Abre el enlace de tu invitación o ingrésalo aquí.' : name ? 'Revisa su perfil y decide si quieres enviarle una solicitud de amistad.' : 'Busca a alguien por su alias o por el enlace que compartió contigo.'}</p>
        <form id="entry" class="entry" ${name ? 'hidden' : ''}>
          <label for="input">${party ? 'Enlace o código de sala' : 'Alias o enlace del perfil'}</label>
          <div class="inline"><input id="input" autocomplete="off" spellcheck="false" maxlength="320" placeholder="${party ? 'https://…/sala#ERI2.…' : '@alias'}" required>
          <button class="button solid" type="submit">${party ? 'Continuar' : 'Buscar'}</button></div>
        </form>
        <div id="invite" ${name ? '' : 'hidden'}>
          <a class="button solid launch" href="${name ? 'sameeri://u/' + name : 'sameeri://amigos/'}" id="open">${party ? 'Unirme en Eri' : 'Ver perfil en Eri'} <span aria-hidden="true">↗</span></a>
          ${
            party
              ? `<button id="copy" class="button quiet" type="button">Copiar invitación</button>
          <details id="legacy"><summary>Usar el código en una versión anterior</summary><label for="code">Código de la sala</label><input id="code" autocomplete="off" readonly></details>`
              : '<a class="button quiet" href="/amigos">Buscar otro perfil</a>'
          }
        </div>
        ${party ? '' : '<a class="link manage" href="sameeri://amigos/">Abrir mis solicitudes en Eri ↗</a>'}
        <div id="notice" role="status" aria-live="polite"></div>
        <p class="small" id="hint">${party ? 'Comparte este enlace solo con quienes quieras invitar.' : 'Las solicitudes se confirman en la aplicación de escritorio.'}</p>
        <p class="small">¿Todavía no tienes Eri? <a href="/instalar" rel="noreferrer">Instalar Eri para Android, Windows o Linux</a></p>
        <noscript>Activa JavaScript o abre el enlace directamente en Eri.</noscript>
      </section>
    </div>
  </main>
</body></html>`;
}

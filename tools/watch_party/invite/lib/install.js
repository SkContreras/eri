import { installer, releases, store } from '../links.js';
import { addDiscord } from './discord.js';

const apk = 'https://github.com/SkContreras/eri/releases/download/v0.1.31/Eri-0.1.31-Android.apk';

// An installation is always a deliberate click. No external scripts,
// analytics or redirects run on pages that can receive invitation links.
export function installation(discordReady = false) {
  return `<!doctype html>
<html lang="es">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="theme-color" content="#10101b">
  <meta name="referrer" content="no-referrer">
  <title>Descargar Eri para Android, Windows y Linux</title>
  <meta name="description" content="Instala Eri, añade tus fuentes y disfruta del anime con tus amigos en una sala sincronizada.">
  <meta property="og:title" content="Eri · Anime en compañía">
  <meta property="og:image" content="https://eri-watch-party.vercel.app/images/invite.jpg">
  <meta property="og:description" content="Descarga Eri para Android, Windows o Linux y únete a una sala desde Discord.">
  <link rel="icon" href="/images/eri.png">
  <link rel="stylesheet" href="/style.css">
</head>
<body class="landing">
  <header class="shell top">
    <a class="brand" href="/" aria-label="Eri, inicio"><img src="/mark.svg" width="43" height="24" alt="">eri</a>
    <a class="link" href="/">Explorar el catálogo ↗</a>
  </header>
  <main class="shell setup">
    <div class="invite-card">
      <img class="invite-hero" src="/images/coast.webp" alt="">
      <section class="invite-info">
        <span class="eyebrow"><i></i>Versión 0.1.31</span>
        <h1>Descarga <em>Eri</em></h1>
        <p>Instala Eri, añade tus fuentes de vídeo y comparte el episodio con tus amigos.</p>
        <div class="hero-actions">
          <a class="button solid" href="${apk}" rel="noreferrer" id="android">
            <svg class="icon" aria-hidden="true"><use href="/icons.svg#download"/></svg>Android · APK</a>
          <a class="button quiet" href="${installer}" rel="noreferrer" id="windows">
            <svg class="icon" aria-hidden="true"><use href="/icons.svg#download"/></svg>Windows · EXE</a>
          <a class="link" href="${store.replaceAll('&','&amp;')}" rel="noreferrer" id="store">Microsoft Store ↗</a>
        </div>
        <p class="small">Android 7 o posterior · 156 MB · <a class="link" href="${apk}.sha256" rel="noreferrer">SHA-256</a></p>
        <p class="small">El instalador de Windows lo proporciona Microsoft.</p>
      </section>
    </div>
    <div class="setup-options">
      <section>
        <h2>Instalar en Android</h2>
        <p>Abre la APK descargada y pulsa Instalar. Si Android pide permiso, autoriza solo el navegador que usaste. Puedes retirar el permiso al terminar.</p>
        <a class="link" href="https://github.com/SkContreras/eri/blob/main/docs/android-mobile.md" rel="noreferrer">Configurar Eri paso a paso ↗</a>
      </section>
      <section>
        <h2>Linux y otras versiones</h2>
        <p>Elige el kit de Linux, el instalador clásico de Windows o la edición portátil.</p>
        <a class="link" href="${releases}" rel="noreferrer" id="releases">Ver descargas en GitHub ↗</a>
      </section>
      <section id="discord">
        <h2>Eri en Discord</h2>
        ${discordReady ? `<p>Escribe <strong>/eri</strong> para buscar anime, abrir episodios o entrar a una sala. Solo necesitas el permiso de comandos.</p>
        <a class="button quiet" href="${addDiscord.replaceAll('&','&amp;')}" id="add-discord" rel="noreferrer">Añadir Eri a Discord ↗</a>` :
        `<p>Activa la actividad de Discord en los ajustes de Eri para compartir lo que ves desde el reproductor.</p>
        <a class="link" href="/sala">Abrir una invitación ↗</a>`}
      </section>
    </div>
  </main>
</body>
</html>`;
}

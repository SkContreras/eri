// Sameeri Desktop 0.1.29 opens this one-time listener before launching AniList.
// No redirect parameters, storage, analytics or network API calls on this page.
(() => {
  'use strict';
  const receiver = 'http://127.0.0.1:49328/eri/anilist';
  const landing = 'https://skcontreras.github.io/eri/anilist/';
  const direct = !location.hash && !location.search;
  let payload = '';
  let denied = false;

  function parseReturn() {
    const fragment = location.hash.slice(1);
    const expected = location.origin + location.pathname === landing && !location.search;
    // Scrub the address even on malformed responses and before any navigation.
    history.replaceState(null, '', location.pathname);
    if (!expected || window.top !== window || !fragment || fragment.length > 8192) return;
    const params = new URLSearchParams(fragment);
    const states = params.getAll('state');
    const tokens = params.getAll('access_token');
    const errors = params.getAll('error');
    // The desktop app checks the exact random value. Only it can accept a login.
    if (states.length !== 1 || !/^[A-Za-z0-9_-]{32}$/.test(states[0])) return;
    const state = states[0];
    if (errors.length === 1 && errors[0] === 'access_denied' && !tokens.length) {
      denied = true;
      payload = new URLSearchParams({state, error: 'access_denied'}).toString();
    } else if (!errors.length && tokens.length === 1 &&
               /^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(tokens[0])) {
      payload = new URLSearchParams({state, access_token: tokens[0]}).toString();
    }
  }

  if (!direct) {
    try { parseReturn(); } catch { payload = ''; }
  }

  let timer;
  function clear() {
    clearTimeout(timer);
    payload = '';
  }
  window.addEventListener('pagehide', clear);
  window.addEventListener('hashchange', () => {
    clear();
    location.replace(location.pathname);
  });

  document.addEventListener('DOMContentLoaded', () => {
    const el = id => document.getElementById(id);
    const root = document.documentElement;
    const bar = document.querySelector('.progress');
    function retry() {
      clear();
      root.dataset.mode = 'error';
      el('title').textContent = 'Vuelve a intentarlo';
      el('message').textContent = 'Este enlace no es válido o ya se usó. Abre Sameeri y pulsa Conectar AniList para solicitar uno nuevo.';
      el('open').hidden = false;
      el('next').hidden = true;
      bar.hidden = true;
    }

    if (window.top !== window) {
      clear();
      document.body.replaceChildren();
      return;
    }
    if (direct) return;
    if (!payload) return retry();
    function forward() {
      if (!payload) return;
      // The fragment is consumed by the local page, which POSTs to its own
      // origin. Never send the credential in a query or custom URI scheme.
      const destination = receiver + '#' + payload;
      clear();
      try { location.replace(destination); } catch { retry(); }
    }
    root.dataset.mode = denied ? 'error' : 'returning';
    el('title').textContent = denied ? 'Acceso cancelado' : 'Autorización recibida';
    el('message').textContent = denied
      ? 'Tu cuenta no se vinculó. En un momento volverás a Sameeri.'
      : 'Te estamos redirigiendo a Sameeri para terminar de vincular tu cuenta de AniList.';
    el('open').hidden = true;
    el('next').hidden = false;
    el('next').addEventListener('click', forward, {once: true});
    bar.hidden = false;
    timer = setTimeout(forward, 1800);
    window.addEventListener('pageshow', event => { if (event.persisted) retry(); });
  }, {once: true});
})();

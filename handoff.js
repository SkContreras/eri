import { animeLink, guildTicket, lobbyMode } from './links.js';

// A browser cannot reliably detect a desktop installation. Offer a normal
// link even when it blocks this single attempt or the user cancels the prompt.
let pending, previous;
function recognized(href) {
  if (href.startsWith('sameeri://sala/')) return !!lobbyMode(href.slice('sameeri://sala/'.length));
  if (href.startsWith('sameeri://discord/')) return guildTicket(href.slice('sameeri://discord/'.length));
  const url = new URL(location.href);
  const route = /^\/anime\/([1-9]\d{0,7})(?:\/([1-9]\d{0,4}))?$/.exec(url.pathname);
  if (!route || url.searchParams.get('abrir') !== '1') return false;
  const link = animeLink(route[1], url.searchParams.get('q'));
  return !!link && href === (route[2] ? link.replace('?q=', '/' + route[2] + '?q=') : link);
}

export function handoff(button, message, instruction) {
  const href = button?.getAttribute('href');
  if (!href || previous === href || window.top !== window || !recognized(href)) return;
  pending?.abort();
  pending = new AbortController();
  const { signal } = pending;
  previous = href;
  if (href.startsWith('sameeri://anime/')) {
    const clean = new URL(location.href);
    clean.searchParams.delete('abrir');
    history.replaceState(null, '', clean.pathname + clean.search);
  }
  const visit = performance.getEntriesByType('navigation')[0];
  if (visit?.type === 'back_forward' || visit?.type === 'reload') return;
  function open() {
    if (document.visibilityState !== 'visible') return;
    document.removeEventListener('visibilitychange', open);
    if (signal.aborted || button.getAttribute('href') !== href) return;
    pending.abort();
    message.textContent = instruction || 'Acepta el aviso del navegador para abrir Eri. Si no aparece, usa el botón de arriba.';
    try { window.location.assign(href); } catch { /* The manual link stays visible. */ }
  }
  button.addEventListener('click', () => pending.abort(), { once: true, signal });
  document.addEventListener('visibilitychange', open, { signal });
  open();
}

if (document.body.dataset.kind === 'discord-anime') {
  handoff(document.querySelector('.launch'), document.getElementById('notice'));
}

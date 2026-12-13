'use strict';
const $ = (id) => document.getElementById(id);
function extract(value) {
  const raw = value.trim().replace(/^Eri Watch Party · /, '');
  const prefix = location.origin + '/#';
  const code = raw.startsWith(prefix) ? raw.slice(prefix.length) : raw;
  return /^ERI2\.[A-Za-z0-9_-]{32}$/.test(code) ? code : null;
}
function show(raw) {
  const code = extract(raw);
  $('notice').textContent = '';
  $('entry').hidden = !!code;
  $('invite').hidden = !code;
  $('code').value = code || '';
  $('input').value = '';
  $('copy').querySelector('span').textContent = 'Copiar código';
  if (!code) {
    if (raw) $('notice').textContent = 'Invitación no válida. Pide al anfitrión el enlace completo de Internet.';
    return;
  }
  $('title').textContent = 'Te invitaron a ver anime.';
  $('intro').textContent = 'Abre el mismo episodio en Eri. En el reproductor, elige Watch Party → Unirme y pega este código.';
}
$('entry').addEventListener('submit', (event) => {
  event.preventDefault();
  show($('input').value);
});
$('code').addEventListener('click', () => $('code').select());
$('copy').addEventListener('click', async () => {
  const code = $('code').value;
  if (!extract(code)) return;
  try {
    await navigator.clipboard.writeText(code);
    $('copy').querySelector('span').textContent = 'Código copiado';
    $('notice').textContent = 'Ahora pégalo en Eri.';
  } catch {
    $('code').select();
    $('notice').textContent = 'Selecciona y copia el código manualmente.';
  }
});
function readInvite() {
  const fragment = location.hash.slice(1);
  if (fragment) history.replaceState(null, '', location.pathname);
  show(fragment);
}
window.addEventListener('hashchange', readInvite);
readInvite();

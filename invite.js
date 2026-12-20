import { handoff } from './handoff.js';
import { profileName, roomCode, lobbyMode, guildTicket, origin } from './links.js';

const byId = (id) => document.getElementById(id);
const form = byId('entry');
const input = byId('input');
const open = byId('open');
const notice = byId('notice');
const isRoom = document.body.dataset.kind === 'room';

const pairedHint = 'Cuando veas «Servidor vinculado» en la aplicación, puedes cerrar esta pestaña.';
function explainLaunch() {
  notice.textContent = open.href?.startsWith('sameeri://discord/')
    ? pairedHint
    : 'Acepta el aviso del navegador para abrir Eri. Si no aparece, instala la última versión de escritorio.';
}
open.addEventListener('click', explainLaunch);
document.querySelector('.manage')?.addEventListener('click', explainLaunch);

if (isRoom) {
  const codeField = byId('code');
  const copy = byId('copy');
  const initialText = byId('intro').textContent;
  const initialHint = byId('hint').textContent;
  const title = byId('title');
  const initialTitle = title.innerHTML;
  const tabTitle = document.title;
  function show(value) {
    if (guildTicket(value)) {
      document.title = 'Vincular servidor de Discord · Eri';
      title.textContent = 'Servidor •' + value.split('.')[1];
      byId('intro').textContent = 'Termina en Eri. Comprueba que los cuatro dígitos coincidan con Discord y pulsa «Vincular servidor» en la aplicación.';
      byId('hint').textContent = 'Si Eri no se abre, pulsa el botón de arriba. El enlace dura 10 minutos. Para renovarlo, usa /eri sala en Discord.';
      byId('invite').hidden = false;
      byId('legacy').hidden = copy.hidden = form.hidden = true;
      codeField.value = input.value = notice.textContent = '';
      open.href = 'sameeri://discord/' + value;
      open.textContent = 'Abrir Eri para confirmar ↗';
      notice.textContent = pairedHint;
      return;
    }
    document.title = tabTitle;
    title.innerHTML = initialTitle;
    copy.hidden = false;
    const code = roomCode(value, location.origin);
    const mode = lobbyMode(code);
    byId('legacy').hidden = !!mode;
    byId('hint').textContent = mode
      ? 'El enlace caduca cuando el anfitrión deja de compartir. Usa una versión de Eri compatible con salas de Discord.'
      : initialHint;
    notice.textContent =
      code || !value ? '' : 'La invitación no es válida. Pide un enlace nuevo al anfitrión.';
    if (!code) {
      codeField.value = '';
      open.removeAttribute('href');
      byId('invite').hidden = true;
      byId('intro').textContent = initialText;
      form.hidden = false;
      return;
    }
    codeField.value = code;
    open.href = 'sameeri://sala/' + code;
    open.textContent = mode === 'R' ? 'Solicitar unirse ↗' : 'Unirme en Eri ↗';
    byId('intro').textContent = mode === 'R'
      ? 'Abre Eri y elige un nombre para enviar tu solicitud. El anfitrión decide quién entra.'
      : mode === 'P'
        ? 'La sala está abierta. Confirma en Eri para seguir el episodio con tus propias fuentes.'
        : 'Te invitaron a una sala privada. Sigue al anfitrión al cambiar de anime o episodio. La reproducción esperará hasta que todos estén listos.';
    input.value = '';
    byId('invite').hidden = false;
    form.hidden = true;
  }
  function consumeFragment() {
    const fragment = location.hash.slice(1);
    if (fragment || location.search) history.replaceState(null, '', '/eri/sala/');
    show(fragment);
    if (guildTicket(fragment)) handoff(open, notice, pairedHint);
    else if (lobbyMode(fragment)) handoff(open, notice);
  }
  consumeFragment();
  window.addEventListener('hashchange', consumeFragment);
  form.addEventListener('submit', (event) => {
    event.preventDefault();
    show(input.value);
  });
  copy.addEventListener('click', async () => {
    const code = roomCode(codeField.value);
    if (!code) return;
    try {
      await navigator.clipboard.writeText(origin + '/sala#' + code);
      notice.textContent = 'Invitación copiada.';
    } catch {
      codeField.closest('details').hidden = false;
      codeField.closest('details').querySelector?.('summary')?.replaceChildren('Copiar el código');
      codeField.closest('details').open = true;
      codeField.select();
      notice.textContent = 'Copia el código seleccionado y compártelo en privado.';
    }
  });
} else {
  form.addEventListener('submit', (event) => {
    event.preventDefault();
    const name = profileName(input.value);
    if (!name) {
      notice.textContent = 'Usa un alias de 3 a 24 letras, números o guiones bajos.';
      input.focus();
      return;
    }
    location.assign(origin + '/u/' + name);
  });
}

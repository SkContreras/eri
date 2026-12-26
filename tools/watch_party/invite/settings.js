import * as account from './account.js';

const $ = id => document.getElementById(id);
const style = window.eriAppearance;
let pending = {}, timer, syncing = false, connected = false, known = 0;
const draft = 'eri.appearance.draft';
function rememberDraft() {
  try {
    if (Object.keys(pending).length && account.owner()) {
      sessionStorage.setItem(draft, JSON.stringify({owner:account.owner(), changes:pending}));
    } else sessionStorage.removeItem(draft);
  } catch { /* The local preferences remain usable even without a session draft. */ }
}
const modes = {auto:'Automática', neutral:'Oscuro neutro', neon:'Morado neón', amber:'Ámbar cálido'};
function status(text) { $('style-status').textContent = text; }
function repaint() {
  const prefs = style.get();
  for (const button of $('appearance').querySelectorAll('[data-columns],[data-theme]')) {
    const {theme, columns} = button.dataset;
    button.setAttribute('aria-pressed', String(theme ? prefs.palette === theme : prefs.columns === +columns));
  }
  const accent = prefs.accent || style.accents[prefs.palette];
  $('accent').value = accent;
  $('swatch-value').textContent = accent.toUpperCase();
  $('swatch-reset').disabled = !prefs.accent;
}
function edit(patch) {
  const stored = style.apply({...style.get(), ...patch}, true);
  repaint();
  if (!stored) status('El navegador bloqueó el guardado local.');
  else status(account.signedIn() ? 'Guardando…' : 'Guardado en este navegador');
  if (!account.signedIn()) return;
  Object.assign(pending, patch);
  rememberDraft();
  saveSoon(350);
}

function saveSoon(delay) {
  clearTimeout(timer);
  timer = setTimeout(syncAppearance,delay);
}
export async function syncAppearance() {
  if (!account.signedIn() || syncing) return;
  syncing = true;
  const patch = pending;
  pending = {};
  let retry = false;
  try {
    const result = await account.library({known,style:patch});
    acceptStyle(result.appearance,result.revision,true);
    if (!Object.keys(pending).length) status('Guardado en tu cuenta');
  } catch {
    if (account.signedIn()) {
      pending = {...patch,...pending};
      retry = true;
      status('Sin conexión. Se volverá a intentar.');
    }
  } finally {
    syncing = false;
    rememberDraft();
    if (retry || Object.keys(pending).length) saveSoon(retry ? 15000 : 350);
  }
}

export function acceptStyle(remote, revision, response = false) {
  if (!remote || !account.signedIn() || (syncing && !response)) return;
  known = revision;
  if (!connected) {
    connected = true;
    try {
      const saved = JSON.parse(sessionStorage.getItem(draft) || 'null');
      if (saved && saved.owner === account.owner()) pending = {...saved.changes,...pending};
    } catch { /* No offline changes for this session. */ }
    if (!Object.keys(remote).length) {
      const local = style.get();
      if (Object.keys(local).some(k => local[k] !== style.defaults[k])) pending = {...local,...pending};
    }
    if (Object.keys(pending).length) saveSoon(350);
  }
  style.apply({...style.defaults,...remote,...pending},true);
  repaint();
}

export function setupSettings() {
  const dialog = document.createElement('dialog');
  dialog.id = 'appearance';
  dialog.setAttribute('aria-labelledby','style-heading');
  dialog.innerHTML = `
    <div class="sheet-top"><div><span>Configuración</span><h2 id="style-heading">Apariencia</h2></div>
    <button class="sheet-close" aria-label="Cerrar configuración" autofocus>×</button></div>
    <fieldset><legend>Columnas del catálogo</legend>
      <div class="density">${[4,6,8].map(n=>`<button data-columns="${n}" aria-label="${n} columnas">
       <span aria-hidden="true">${'<i></i>'.repeat(n)}</span>${n}</button>`).join('')}</div>
      <p>Se aplica a Descubrir, búsquedas y Mis listas. En pantallas pequeñas caben menos columnas. Los carruseles y las extensiones mantienen su tamaño.</p>
    </fieldset>
    <fieldset><legend>Paleta de colores</legend>
      <div class="themes">${Object.entries(modes).map(([value,label])=>`
        <button data-theme="${value}"><span class="swatches" aria-hidden="true"><i></i><i></i><i></i></span>${label}</button>`).join('')}</div>
    </fieldset>
    <div class="accent-line"><label for="accent">Color de acento</label>
      <button id="swatch-reset" title="Usar acento de la paleta" aria-label="Usar acento de la paleta">↺</button>
      <label class="picker"><input id="accent" type="color"><span id="swatch-value"></span></label>
    </div>
    <div class="sheet-end"><button id="restore-style">Restablecer valores por defecto</button>
    <p role="status" id="style-status"></p></div>`;
  document.body.append(dialog);
  $('customize').onclick = () => {
    repaint();
    if (account.signedIn()) void syncAppearance();
    dialog.showModal();
  };
  dialog.querySelector('.sheet-close').onclick = () => dialog.close();
  dialog.addEventListener('click', event => {
    if (event.target === dialog && event.clientX < dialog.getBoundingClientRect().left) dialog.close();
    const data = event.target.closest('button')?.dataset;
    if (data?.columns) edit({columns:Number(data.columns)});
    if (data?.theme) edit({palette:data.theme,accent:null});
  });
  $('accent').oninput = () => edit({accent:$('accent').value});
  $('swatch-reset').onclick = () => edit({accent:null});
  $('restore-style').onclick = () => edit(style.defaults);
  addEventListener('eri-style', repaint);
  addEventListener('eri-signout', () => {
    clearTimeout(timer);
    pending = {};
    connected = false;
    known = 0;
    rememberDraft();
    status('');
  });
  addEventListener('online', () => { if (Object.keys(pending).length) void syncAppearance(); });
  dialog.addEventListener('close', () => { if (Object.keys(pending).length) void syncAppearance(); });
  repaint();
}

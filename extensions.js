import { setupSettings, syncAppearance } from './settings.js';
import * as account from './account.js';

const $ = id => document.getElementById(id);
const repositoryRoot = 'https://raw.githubusercontent.com/SkContreras/eri/main/';
const base = new URL('.', import.meta.url);
const languages = { es:'Español', en:'Inglés', all:'Multilingüe' };
const services = { anilist:'AniList', tmdb:'TMDB', animethemes:'AnimeThemes' };
const choices = {
  Language: ['Idioma', {es:'Español',en:'English',be:'Беларуская',fr:'Français',hu:'Magyar',hi:'हिन्दी',id:'Indonesia',ja:'日本語',pl:'Polski',ru:'Русский',ryu:'琉球',uk:'Українська',zh:'简体中文',zhHant:'繁體中文'}],
  Theme: ['Tema en Android',{system:'Del sistema',light:'Claro',dark:'Oscuro',black:'Negro'}],
  ListMode: ['Episodios',{grid:'Cuadrícula',list:'Lista'}],
  ReadingMode: ['Lectura de manga',{ standard:'Estándar',rightToLeft:'Derecha a izquierda',webTonn:'Vertical' }],
  SameeriHomeRotation: ['Rotar el carrusel',true],
  SameeriHomeRotationSeconds: ['Intervalo del carrusel',{8:'8 s',12:'12 s',20:'20 s'}],
  SameeriHomeRecommendationCount: ['Recomendaciones',{3:'3',6:'6',8:'8'}],
  SameeriHomeAnimations: ['Animaciones de inicio',true],
  SameeriHomeAutoplay: ['Avances en inicio',true],
  SameeriHomeFullPreview: ['Avances completos',false],
  SameeriHomePreviewSeconds: ['Duración máxima del avance',{0:'Según perfil',10:'10 s',15:'15 s',20:'20 s',30:'30 s'}],
  SameeriMusicAutoplay: ['Reproducción automática de música',false],
  detailAutoplay: ['Avances en fichas',true],
  detailHideSpoilers: ['Ocultar spoilers',false],
  'video.aniSkip.enabled': ['Detectar introducciones y créditos',true],
  'video.aniSkip.autoIntro': ['Saltar introducciones',true],
  'video.aniSkip.autoNext': ['Siguiente episodio automático',true],
  AutoTracking: ['Actualizar progreso en AniList',true],
  SameeriAnimeThemesEnabled: ['Permitir consultas a AnimeThemes',false],
};
const editionKey = 'eri.extension-edition';
let store = true;
try { store = localStorage.getItem(editionKey) !== 'desktop'; } catch {}
const requested = new URL(location.href).searchParams.get('edicion');
if (requested === 'store' || requested === 'desktop') store = requested === 'store';
let catalog, state, kind = '', installed = false, busy = false, signedOut = false;
const dialog = document.querySelector('dialog');
const element = (name, title) => {
  const el = document.createElement(name);
  if (title) el.textContent = title;
  return el;
};
function modal(id, title) {
  for (const name of ['help','login','profile']) $(name).hidden = name !== id;
  $('dialog-title').textContent = title;
  $('feedback').textContent = '';
  if (!dialog.open) dialog.showModal();
  dialog.scrollTop = 0;
}
function showLogin() { modal('login', 'Iniciar sesión'); }
function chooseEdition(useStore, remember = true) {
  store = useStore;
  if (remember) {
    try { localStorage.setItem(editionKey, store ? 'store' : 'desktop'); } catch {}
  }
  $('store').setAttribute('aria-pressed', String(store));
  $('desktop').setAttribute('aria-pressed', String(!store));
  $('repository').hidden = $('copy-repository').hidden = $('store-help').hidden = !store;
  $('more').hidden = $('desktop-help').hidden = store;
  $('repo-fallback').hidden = $('advanced').hidden = true;
  $('more').setAttribute('aria-expanded', 'false');
  $('adult').checked = false;
  $('tagline').textContent = store ? 'Elige una extensión o añade el repositorio para instalar varias.' : 'Añade nuevas fuentes de anime y manga a Eri.';
  $('edition-info').textContent = store ? 'Revisa el código y autoriza la instalación en Eri.' : 'Para la versión de Windows o Linux descargada desde GitHub.';
  $('status').textContent = '';
  render();
}
$('store').onclick = () => chooseEdition(true);
$('desktop').onclick = () => chooseEdition(false);
$('repository').onclick = () => {
  $('edition-info').textContent = 'Permite abrir Eri. Si no se abre, copia la URL en Extensiones → Repositorios.';
};
$('copy-repository').onclick = async () => {
  const field = $('repo-fallback').querySelector('input');
  try {
    await navigator.clipboard.writeText(field.value);
    $('edition-info').textContent = 'URL copiada. Pégala en Extensiones → Repositorios de Eri.';
  } catch {
    $('repo-fallback').hidden = false;
    field.focus();
    field.select();
  }
};
chooseEdition(store, false);
$('guide').onclick = () => modal('help','Cómo instalar');
$('close').onclick = () => dialog.close();
$('account').onclick = () => {
  if (!account.signedIn()) return showLogin();
  modal('profile', 'Mi cuenta');
  profile();
  void refresh();
};
for (const button of document.querySelectorAll('[data-provider]')) {
  button.onclick = () => account.login(button.dataset.provider).catch(() => {
    $('feedback').textContent = 'Permite el almacenamiento en esta pestaña para iniciar sesión.';
  });
}
function reset() {
  state = null;
  installed = false;
  $('identity').textContent = '';
  $('settings').replaceChildren();
  $('connections').replaceChildren();
  $('devices').replaceChildren();
  $('updated').textContent = '';
  $('account').querySelector('span').textContent = 'Iniciar sesión';
  render();
}
$('logout').onclick = async () => {
  signedOut = true;
  dialog.close();
  reset();
  $('status').textContent = '';
  try { await account.logout(); }
  catch { $('status').textContent = 'Se cerró la sesión en esta pestaña. No se pudo confirmar el cierre en el servidor.'; }
};
async function refresh(changes) {
  if (!account.signedIn() || busy) return;
  busy = true;
  $('account').querySelector('span').textContent = 'Mi cuenta';
  $('settings').inert = $('connections').inert = true;
  try {
    state = await account.exchange(changes);
    if (!changes) void syncAppearance();
    const previous = $('devices').value;
    $('devices').replaceChildren(...state.devices.map(d => new Option(d.platform+' · '+d.id.slice(0,4),d.id)));
    if (state.devices.some(d => d.id === previous)) $('devices').value = previous;
    $('status').textContent = '';
    $('feedback').textContent = changes ? 'Cambios guardados' : '';
    if (dialog.open && !$('profile').hidden) profile();
    render();
  } catch (error) {
    if (signedOut) return;
    if (!account.signedIn()) {
      reset();
      if (dialog.open) showLogin();
    }
    const conflict = error.message === 'conflict';
    const target = dialog.open ? $('feedback') : $('status');
    target.textContent = conflict ? 'Hay cambios en otro dispositivo. Se actualizaron los datos. Vuelve a intentarlo.'
      : !account.signedIn() ? 'Vuelve a iniciar sesión para acceder a tu cuenta.'
      : 'No se pudo actualizar la cuenta. Comprueba la conexión e inténtalo de nuevo.';
    if (conflict) {
      try { state = await account.exchange(); } catch { /* retry on focus */ }
    }
    if (state && dialog.open && !$('profile').hidden) profile();
  } finally {
    $('settings').inert = $('connections').inert = busy = false;
  }
}
function profile() {
  $('identity').textContent = account.identity();
  if (!state) return;
  $('connections').replaceChildren(element('h3','Cuentas vinculadas'));
  for (const [key, name] of Object.entries(services)) {
    const linked = state.linked[key];
    const row = element('div');
    row.className = 'row';
    const label = element('span',name);
    label.append(element('small', linked ? (key === 'tmdb' ? linked : 'ID '+linked) : 'Sin vincular'));
    const action = element(linked ? 'button' : 'a',linked ? 'Desvincular' : 'Vincular en Eri ↗');
    if (linked) {
      action.onclick = () => {
        if (confirm('¿Desvincular '+name+' de tu cuenta y de los equipos conectados?')) {
          void refresh({expected:state.revision,links:{[key]:null}});
        }
      };
    } else action.href = 'sameeri://accounts/'+key;
    row.append(label,action);
    $('connections').append(row);
  }
  $('settings').replaceChildren();
  for (const [key,[label,values]] of Object.entries(choices)) {
    const row = element('label',label);
    row.className = 'row';
    const toggle = typeof values === 'boolean';
    const input = element(toggle ? 'input' : 'select');
    if (toggle) {
      input.type = 'checkbox';
      input.checked = state.settings[key] ?? values;
    } else {
      input.append(new Option('Sin definir','',false,false));
      input.firstChild.disabled = true;
      for (const [v,name] of Object.entries(values)) input.append(new Option(name,v));
      input.value = state.settings[key] ?? '';
    }
    input.onchange = () => {
      const value = toggle ? input.checked : ['SameeriHomeRotationSeconds','SameeriHomeRecommendationCount','SameeriHomePreviewSeconds'].includes(key) ? Number(input.value) : input.value;
      void refresh({expected:state.revision,prefs:{[key]:value}});
    };
    row.append(input);
    $('settings').append(row);
  }
}
// Only save a local file after verifying its bytes against the current catalog.
async function savePackage(link, digest) {
  if (link.hasAttribute('aria-busy')) return;
  link.setAttribute('aria-busy','true');
  $('status').textContent = '';
  try {
    const response = await fetch(link.href, {redirect:'error',signal:AbortSignal.timeout(20000)});
    if (!response.ok) throw Error('unavailable');
    const bytes = await response.arrayBuffer();
    const hash = new Uint8Array(await crypto.subtle.digest('SHA-256',bytes));
    const actual = Array.from(hash,byte => byte.toString(16).padStart(2,'0')).join('');
    if (actual !== digest) throw Error('digest');
    const file = element('a');
    file.download = link.download;
    file.href = URL.createObjectURL(new Blob([bytes],{type:'application/octet-stream'}));
    file.click();
    setTimeout(() => URL.revokeObjectURL(file.href),60000);
  } catch (error) {
    $('status').textContent = error.message === 'digest'
      ? 'El archivo no coincide con el catálogo. Recarga la página antes de volver a intentarlo.'
      : 'No se pudo descargar la extensión. Comprueba la conexión e inténtalo de nuevo.';
  } finally {
    link.removeAttribute('aria-busy');
  }
}
function render() {
  if (!catalog) return;
  const device = state?.devices.find(d => d.id === $('devices').value);
  $('machines').hidden = !device;
  if (device) $('updated').textContent = 'Último informe · '+new Date(device.updated).toLocaleString('es');
  $('all').setAttribute('aria-pressed', String(!installed));
  $('installed').setAttribute('aria-pressed', String(installed));
  const term = $('filter').value.trim().toLowerCase();
  const language = $('language').value;
  $('cards').replaceChildren();
  for (const ext of catalog) {
    const id = ext.package;
    const present = device?.packages[id];
    if ((installed && !present) || (kind && kind !== ext.type) || (language && language !== ext.lang) ||
        (store ? ![undefined,false,'false'].includes(ext.nsfw) : String(ext.nsfw)==='true' && !$('adult').checked) ||
        (store && (!/^[a-z0-9][a-z0-9._-]{0,127}$/i.test(id) || id.includes('..') ||
          id === 'eriopenanimation' || !/^[a-f0-9]{64}$/.test(ext.sha256))) ||
        ![ext.name,id,ext.author].join(' ').toLowerCase().includes(term)) continue;
    const tile = $('tile').content.cloneNode(true);
    const find = selector => tile.querySelector(selector);
    find('img').src = repositoryRoot+'icons/extensions/'+id+'.png?v='+ext.sha256;
    find('h2').textContent = ext.name;
    find('small').textContent = (store ? ext.author+' · ' : '') + new URL(ext.webSite).hostname;
    const [type,lang,ver] = tile.querySelectorAll('.meta span');
    type.textContent = (ext.type === 'manga' ? 'Manga' : 'Anime')+(String(ext.nsfw)==='true' ? ' · +18' : '');
    lang.textContent = languages[ext.lang];
    ver.textContent = ext.version;
    const install = find('.install');
    const action = store ? $('repository').getAttribute('href')+'/' : 'sameeri://extension/';
    install.href = action+id+'/'+ext.sha256;
    install.querySelector('span').textContent = store ? 'Añadir a Eri' : 'Instalar en Eri';
    install.setAttribute('aria-label',store ? 'Añadir a Eri, '+ext.name : 'Instalar '+ext.name+' en Eri');
    if (present && store) {
      ver.textContent += ' · En equipo '+present;
    }
    if (present && !store) {
      install.classList.add('present');
      install.querySelector('span').textContent = 'Instalada · '+present;
      install.querySelector('use').setAttribute('href',new URL('icons.svg#check',base));
      install.setAttribute('aria-label',ext.name+' instalada en '+device.platform+'. Abrir en Eri');
    }
    install.onclick = () => {
      $('status').textContent = store
        ? 'Confirma en la edición de Microsoft Store. Si no se abre, pulsa Cómo instalar.'
        : 'Confirma en Eri. Si la aplicación no se abre, usa la flecha para descargar el archivo.';
    };
    const download = find('.download');
    download.href = repositoryRoot+'extensions/'+id+'.js?v='+ext.sha256;
    download.download = id+'.js';
    download.onclick = event => {
      event.preventDefault();
      void savePackage(download,ext.sha256);
    };
    download.title = 'Descargar '+ext.name+' (.js)';
    download.setAttribute('aria-label',download.title);
    $('cards').append(tile);
  }
  $('empty').hidden = !!$('cards').childElementCount;
  const missing = installed && !device;
  $('empty').querySelector('p').textContent = missing
    ? 'Inicia sesión con esta cuenta en Eri 0.1.22 o posterior para ver tus equipos.'
    : installed ? 'No hay extensiones instaladas que coincidan con estos filtros.' : 'No se encontraron extensiones.';
  $('empty').querySelector('button').textContent = missing ? 'Abrir Eri' : 'Limpiar filtros';
}
function setKind(value) {
  kind = value;
  for (const button of $('types').children) button.setAttribute('aria-pressed',String(button.dataset.kind === kind));
  render();
}
for (const button of $('types').children) button.onclick = () => setKind(button.dataset.kind);
$('empty').querySelector('button').onclick = () => {
  if (installed && !state?.devices.length) return location.assign('sameeri://accounts/eri');
  $('filter').value = $('language').value = '';
  installed = false;
  setKind('');
};
$('all').onclick = () => { installed = false; render(); };
$('installed').onclick = () => {
  if (!account.signedIn()) return showLogin();
  installed = true;
  render();
  void refresh();
};
$('more').onclick = () => {
  $('advanced').hidden = !$('advanced').hidden;
  $('more').setAttribute('aria-expanded',String(!$('advanced').hidden));
};
$('filter').oninput = $('language').onchange = $('adult').onchange = $('devices').onchange = render;
document.addEventListener('keydown', event => {
  if (event.key !== '/' || document.querySelector('dialog[open]') || event.target === $('filter')) return;
  event.preventDefault();
  $('filter').focus();
});
window.addEventListener('focus', () => void refresh());
setInterval(() => { if (!document.hidden && !dialog.open) void refresh(); }, 30000);
// Both hosts read the same public index. Versioned URLs keep new bytes
// separate from cached downloads and let an open tab pick up releases.
let lastCheck = -1;
let catalogError = false;
async function updateCatalog() {
  const minute = Math.floor(Date.now() / 60000);
  if (document.hidden || lastCheck === minute) return;
  lastCheck = minute;
  try {
    const response = await fetch(repositoryRoot+'index.json?t='+minute, {
      cache:'no-store', credentials:'omit', redirect:'error', signal:AbortSignal.timeout(15000)
    });
    if (!response.ok) throw Error('index');
    const data = await response.json();
    const ids = new Set();
    if (!Array.isArray(data) || !data.length) throw Error('empty');
    for (const entry of data) {
      const id = entry.package;
      if (typeof id !== 'string' || !/^[a-z0-9][a-z0-9._-]{0,99}$/i.test(id) ||
          id.includes('..') || ids.has(id.toLowerCase()) ||
          !/^[a-f0-9]{64}$/.test(entry.sha256) || !entry.name || !entry.version ||
          !['https:', 'http:'].includes(new URL(entry.webSite).protocol)) throw Error('entry');
      ids.add(id.toLowerCase());
    }
    if (catalogError) $('status').textContent = '';
    catalogError = false;
    if (JSON.stringify(catalog) !== JSON.stringify(data)) {
      catalog = data;
      render();
    }
  } catch {
    catalogError = true;
    $('status').textContent = catalog
      ? 'No se pudo actualizar el catálogo. Se muestra la última versión consultada.'
      : 'No se pudo cargar el catálogo. Se reintentará automáticamente.';
  }
}
document.addEventListener('visibilitychange', updateCatalog);
setInterval(updateCatalog, 60000);
void updateCatalog();
setupSettings();
window.addEventListener('eri-signout', () => {
  reset();
  if (dialog.open) showLogin();
});
account.start().then(() => {
  if (new URLSearchParams(location.search).get('cuenta') === '1') {
    history.replaceState(null,'',location.pathname);
    if (account.signedIn()) { modal('profile','Mi cuenta'); } else showLogin();
  }
  return refresh();
}).catch(() => {
  $('status').textContent = 'No se completó el inicio de sesión. Vuelve a intentarlo.';
});

import { hasOwn, catalogue, genres, sections, validId, selectionFor } from './catalog.js';
import { animeLink, roomCode } from './links.js';

const $ = (id) => document.getElementById(id);
const make = (tag, cls, text) => {
  const node = document.createElement(tag);
  if (cls) node.className = cls;
  if (text != null) node.textContent = text;
  return node;
};
function icon(name) {
  const ns = 'http://www.w3.org/2000/svg';
  const svg = document.createElementNS(ns, 'svg');
  const use = document.createElementNS(ns, 'use');
  svg.setAttribute('class', 'icon');
  svg.setAttribute('aria-hidden', 'true');
  use.setAttribute('href', '/eri/icons.svg#' + name);
  svg.append(use);
  return svg;
}

// Pre-v0.1.14 links used the root fragment. Resolve them before any API call.
function routeInvitation() {
  const raw = location.hash.slice(1);
  if (!raw) return false;
  const code = roomCode(raw);
  if (code || raw.startsWith('ERI2.')) {
    location.replace('/eri/sala/#' + (code ?? 'invalid'));
    return true;
  }
  return false;
}
window.addEventListener('hashchange', routeInvitation);
// Each title has an independent storage key. Tabs updating different titles
// never overwrite one another, even before a storage event is delivered.
const savedKey = 'eri.web.saved.v1';
const prefix = 'eri.web.saved.v2.';
function readSaved() {
  try {
    const legacy = JSON.parse(localStorage.getItem(savedKey) || '[]');
    const saved = new Map();
    for (const id of Array.isArray(legacy) ? legacy : []) {
      if (validId(id) && !saved.has(id)) saved.set(id, -saved.size);
    }
    for (let i = 0; i < localStorage.length; i++) {
      const key = localStorage.key(i);
      if (!key?.startsWith(prefix)) continue;
      const id = Number(key.slice(prefix.length));
      if (!validId(id)) continue;
      const time = Number(localStorage.getItem(key));
      if (time > 0) saved.set(id, time);
      else saved.delete(id);
    }
    return [...saved.keys()].sort((a, b) => saved.get(b) - saved.get(a));
  } catch {
    return [];
  }
}

let ids = readSaved();
let saved = new Set(ids);
let dirty = false;
let page = 1,
  section = 'trending',
  term = '',
  user = '',
  filter = 'CURRENT';
let pending, toastTimer, detail;
const lists = { saved: 'Guardados', public: 'Listas de AniList' };
const isList = () => hasOwn(lists, section);
const results = $('results');
const dialog = $('details');

function say(text) {
  clearTimeout(toastTimer);
  $('toast').textContent = text;
  $('toast').hidden = false;
  toastTimer = setTimeout(() => {
    $('toast').hidden = true;
  }, 2700);
}
function stateOf(button, id, full = false) {
  const on = saved.has(id);
  if (!full && button.getAttribute('aria-pressed') === String(on)) return;
  const label = on ? 'Quitar de guardados' : 'Guardar para después';
  button.setAttribute('aria-label', label);
  button.setAttribute('aria-pressed', String(on));
  button.title = label;
  if (full) button.replaceChildren(icon('bookmark'), on ? 'Guardado' : 'Guardar');
}
function refreshSaved(next) {
  const previous = saved;
  ids = next;
  saved = new Set(ids);
  for (const btn of results.querySelectorAll('[data-id]')) {
    const id = Number(btn.dataset.id);
    if (previous.has(id) !== saved.has(id)) stateOf(btn, id);
  }
  if (detail) stateOf($('save'), detail.id, true);
  if (section === 'saved') {
    if (dialog.open) dirty = true;
    else load();
  }
}
function toggle(id) {
  if (!validId(id)) return;
  const remove = saved.has(id);
  try {
    // A zero overrides an ID inherited from the previous list format.
    localStorage.setItem(prefix + id, remove ? '0' : String(Date.now()));
  } catch {
    const warning = 'Activa el almacenamiento del navegador para guardar animes.';
    if (dialog.open) $('open-note').textContent = warning;
    else say(warning);
    return;
  }
  refreshSaved(readSaved());
  if (!dialog.open) say(remove ? 'Se quitó de tu lista' : 'Guardado en Mis listas');

}

function photo(img, url, fallback, alt = '') {
  img.alt = alt;
  img.referrerPolicy = 'no-referrer';
  img.onerror = () => {
    img.onerror = null;
    img.src = fallback;
  };
  img.src = url || fallback;
}
function info(item) {
  return [
    item.year,
    item.format,
    item.format !== 'Película' && item.episodes ? item.episodes + ' ep.' : null,
  ]
    .filter(Boolean)
    .join(' · ');
}
function show(item) {
  detail = item;
  $('anime-title').textContent = item.title;
  $('info').textContent = [info(item), item.score ? '★ ' + item.score : null]
    .filter(Boolean)
    .join(' · ');
  $('genres').textContent = item.genres.map((g) => genres[g]).join('  ·  ');
  $('summary').lang = item.language;
  $('summary').textContent = item.summary || '';
  $('summary').hidden = !item.summary;
  photo($('banner'), item.banner, '/eri/images/city.webp');
  photo($('poster'), item.cover, '/eri/images/shark.webp', item.title);
  const href = animeLink(item.id, item.search);
  $('open-episode').hidden = !href;
  if (href) $('open-episode').href = href;
  $('anilist').href = 'https://anilist.co/anime/' + item.id;
  $('open-note').textContent = '';
  stateOf($('save'), item.id, true);
  dialog.showModal();
  dialog.scrollTop = 0;
}

function card(item, index) {
  const box = make('article', 'card');
  const main = make('button', 'card-body');
  main.type = 'button';
  main.setAttribute('aria-label', 'Ver ficha de ' + item.title);
  main.addEventListener('click', () => show(item));
  const picture = make('span', 'picture');
  const img = make('img');
  img.loading = index < 6 ? 'eager' : 'lazy';
  img.decoding = 'async';
  photo(img, item.cover, '/eri/images/shark.webp');
  picture.append(img);
  if (item.score) {
    const score = make('span', 'score', item.score);
    score.prepend(icon('star'));
    picture.append(score);
  }
  const title = make('strong', '', item.title);
  title.title = item.title;
  main.append(picture, title, make('span', 'meta', info(item)));
  const save = make('button', 'icon-button bookmark');
  save.type = 'button';
  save.dataset.id = item.id;
  save.append(icon('bookmark'));
  stateOf(save, item.id);
  save.addEventListener('click', () => toggle(item.id));
  box.append(main, save);
  return box;
}
function empty(title, note, retry = false) {
  results.replaceChildren();
  $('empty').hidden = false;
  $('empty-title').textContent = title;
  $('empty-note').textContent = note;
  $('retry').hidden = !retry;
}
function context(text) {
  $('context').textContent = text;
  $('context').hidden = !text;
}
function view() {
  $('hero').hidden = isList() || !!term;
  $('heading').textContent = isList()
    ? 'Mis listas'
    : term
      ? 'Resultados para “' + term + '”'
      : 'Explorar anime';
  $('filter').hidden = isList();
  $('public-list').hidden = section !== 'public';
  for (const link of document.querySelectorAll('[data-view]')) {
    if ((link.dataset.view === 'lists') === isList()) link.setAttribute('aria-current', 'page');
    else link.removeAttribute('aria-current');
  }
  const available = isList() ? lists : term ? {} : sections;
  $('views').hidden = !!term;
  if (!hasOwn(available, $('views').firstElementChild?.dataset.category)) {
    $('views').replaceChildren();
    for (const [value, label] of Object.entries(available)) {
      const btn = make('button', 'tab', label);
      btn.type = 'button';
      btn.dataset.category = value;
      btn.addEventListener('click', () => {
        if (section === value) return;
        section = value;
        user = '';
        remember();
        load();
      });
      $('views').append(btn);
    }
  }
  for (const btn of $('views').children)
    btn.setAttribute('aria-pressed', String(btn.dataset.category === section));
}

async function load(append = false) {
  pending?.abort();
  const controller = (pending = new AbortController());
  const next = append ? page + 1 : 1;
  const config = { section, genre: $('genre').value, term, user, filter, page: next, ids };
  view();
  if (!append) {
    page = 1;
    results.replaceChildren();
    $('empty').hidden = true;
  }
  $('more').hidden = true;
  context(section === 'saved' ? 'Tus favoritos web se guardan solo en este navegador.' : '');
  results.setAttribute('aria-busy', 'false');
  if (section === 'public' && !user) return;
  if (section === 'saved' && !ids.length) {
    empty(
      'Aún no guardas ningún anime',
      'En Descubrir, pulsa el marcador de una portada para encontrarla aquí.',
    );
    return;
  }
  if (!append) for (let i = 0; i < 6; i++) results.append(make('div', 'placeholder'));
  results.setAttribute('aria-busy', 'true');
  const timer = setTimeout(() => controller.abort(), 9000);
  try {
    const response = await catalogue(config, controller.signal);
    if (pending !== controller) return;
    if (!append) results.replaceChildren();
    const seen = new Set(
      Array.from(results.querySelectorAll('[data-id]'), (v) => Number(v.dataset.id)),
    );
    for (const item of response.items) {
      if (seen.has(item.id)) continue;
      results.append(card(item, results.children.length));
      seen.add(item.id);
    }
    page = next;
    $('more').hidden = !response.more;
    $('empty').hidden = results.childElementCount > 0;
    if (!results.childElementCount) {
      empty(
        section === 'public' ? 'No hay títulos visibles en esta lista' : 'No hay coincidencias',
        section === 'public'
          ? 'Prueba otro estado o consulta otra lista pública.'
          : 'Prueba con otro título o cambia el género.',
      );
    }
  } catch (error) {
    if (pending !== controller) return;
    const message =
      error.message === 'rate'
        ? 'AniList está recibiendo muchas solicitudes. Vuelve a intentarlo en un minuto.'
        : error.message === 'user'
          ? 'No se pudo consultar esa lista. Verifica el nombre y que sea pública.'
          : 'No se pudo conectar con AniList. Revisa la conexión y vuelve a intentarlo.';
    if (append) {
      $('more').hidden = false;
      context(message);
      return;
    }
    const fallback = section === 'public' || section === 'airing' ? [] : selectionFor(config);
    if (!fallback.length) {
      empty('No pudimos cargar los títulos', message, true);
    } else {
      results.replaceChildren(...fallback.map(card));
      context(message + (section === 'saved' ? ' Solo se muestran guardados disponibles en la selección de Eri.' : ' Mientras tanto, puedes explorar la selección de Eri.'));
      const retry = make('button', 'tab', 'Volver a intentar');
      retry.addEventListener('click', () => load());
      $('context').append(' ', retry);
    }
  } finally {
    clearTimeout(timer);
    if (pending === controller) results.setAttribute('aria-busy', 'false');
  }
}

function remember() {
  history.replaceState({ section, genre: $('genre').value }, '');
}
function route() {
  dirty = false;
  user = '';
  if (routeInvitation()) return;
  if (dialog.open) dialog.close();
  const url = new URL(location.href);
  const showLists = url.pathname === '/eri/listas/';
  const selected = history.state?.section;
  section = hasOwn(showLists ? lists : sections, selected)
    ? selected : showLists ? 'saved' : 'trending';
  term = showLists ? '' : (url.searchParams.get('q') || '').trim().slice(0, 90);
  $('q').value = term;
  const genre = history.state?.genre;
  $('genre').value = !showLists && hasOwn(genres, genre) ? genre : '';
  load();
}
function navigate(href) {
  history.pushState(null, '', href);
  route();
  window.scrollTo(0, 0);
}

for (const [key, label] of Object.entries(genres).sort((a, b) => a[1].localeCompare(b[1], 'es'))) {
  $('genre').add(new Option(label, key));
}
for (const link of document.querySelectorAll('[data-view]')) {
  link.addEventListener('click', (event) => {
    if (
      event.button === 0 &&
      !event.metaKey &&
      !event.ctrlKey &&
      !event.shiftKey &&
      !event.altKey
    ) {
      event.preventDefault();
      navigate(link.pathname);
    }
  });
}
window.addEventListener('popstate', route);
window.addEventListener('storage', (event) => {
  if (event.key === savedKey || event.key === null || event.key.startsWith(prefix)) {
    refreshSaved(readSaved());
  }
});
$('search').addEventListener('submit', (event) => {
  event.preventDefault();
  const input = $('q').value.trim();
  if (!input && !term) {
    $('q').focus();
    return;
  }
  navigate(input ? '/eri/?q=' + encodeURIComponent(input) : '/eri/');
});
$('q').addEventListener('input', () => {
  if (!$('q').value && term) navigate('/eri/');
});
window.addEventListener('keydown', (event) => {
  if (
    event.key === '/' &&
    !dialog.open &&
    !event.ctrlKey &&
    !event.metaKey &&
    !event.altKey &&
    !event.target.matches('input,select,textarea')
  ) {
    event.preventDefault();
    $('q').focus();
  }
});
$('public-list').addEventListener('submit', (event) => {
  event.preventDefault();
  user = $('username').value.trim();
  filter = $('status').value;
  if (user) load();
});
function invalidateList() {
  if (!user) return;
  user = '';
  if (section === 'public') load();
}
$('username').addEventListener('input', invalidateList);
$('status').addEventListener('change', invalidateList);
$('genre').addEventListener('change', () => {
  remember();
  load();
});
$('retry').addEventListener('click', () => load());
$('more').addEventListener('click', () => load(true));
$('close').addEventListener('click', () => dialog.close());
dialog.addEventListener('click', (event) => {
  if (event.target !== dialog) return;
  const rect = dialog.getBoundingClientRect();
  if (
    event.clientX < rect.left ||
    event.clientX > rect.right ||
    event.clientY < rect.top ||
    event.clientY > rect.bottom
  )
    dialog.close();
});
dialog.addEventListener('close', () => {
  detail = null;
  if (dirty && section === 'saved') load();
  dirty = false;
});
$('open-episode').addEventListener('click', () => {
  $('open-note').textContent =
    'Acepta el aviso para abrir la búsqueda en Eri. Si no se abre, instala la última versión de escritorio.';
});
$('save').addEventListener('click', () => {
  if (detail) toggle(detail.id);
});
route();

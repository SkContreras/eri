// Package the existing Eri site for the /eri/ project site on GitHub Pages.
// Build in a staging directory. No server functions, secrets or Vercel files
// are included, and the existing privacy and terms pages stay in gh-pages.
import './build_web.mjs';
import { cp, mkdir, readFile, rm, writeFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import { origin } from './invite/links.js';
import { buildAniList } from './build_anilist.mjs';

const build = fileURLToPath(new URL('../../build/', import.meta.url));
const source = join(build, 'eri-web');
const out = join(build, 'eri-pages');
const base = '/eri/';
const site = 'https://skcontreras.github.io' + base;
const read = name => readFile(join(source, name), 'utf8');
async function write(name, content) {
  const path = join(out, name);
  await mkdir(dirname(path), { recursive: true });
  await writeFile(path, content);
}

// Fail the build if a route changes upstream rather than ship a broken path.
function rewrite(text, pairs) {
  for (const [from, to] of pairs) {
    if (!text.includes(from)) throw new Error('Expected web route ' + from);
    text = text.replaceAll(from, to);
  }
  return text;
}

await rm(out, { recursive: true, force: true });
await mkdir(out, { recursive: true });
await write('.nojekyll', '');
await buildAniList(out);
for (const name of ['fonts', 'images', 'icons.svg', 'mark.svg', 'catalog.js', 'extensiones.js', 'extensiones.css', 'packages', 'extensions.js', 'account.js', 'cloud.js', 'handoff.js', 'appearance.js', 'appearance.css', 'settings.js', 'library.js']) {
  await cp(join(source, name), join(out, name), { recursive: true });
}

// GitHub Pages serves static directories. Retain the applicable content
// policy in markup because this host does not serve vercel.json headers.
const policy = JSON.parse(await read('vercel.json')).headers[0].headers
  .find(header => header.key === 'Content-Security-Policy').value
  .split('; ').filter(rule => !rule.startsWith('frame-ancestors ')).join('; ');
function html(text) {
  return text
    .replace(/<head>/, '<head>\n    <meta http-equiv="Content-Security-Policy" content="' + policy + '">')
    .replace(/(href|src)="\/(listas|sala|amigos|extensiones|tienda|instalar)(?=["#])/g, '$1="' + base + '$2/')
    .replace(/(href|src)="\/(?!eri\/)/g, '$1="' + base)
    .replaceAll(origin + '/images/', site + 'images/')
    .replaceAll(origin + '/sala"', site + 'sala/"')
    .replaceAll(origin + '/amigos"', site + 'amigos/"');
}
const index = html(rewrite(await read('index.html'), [
  ['https://skcontreras.github.io/eri/privacidad/', '/privacidad/'],
  ['</footer>', '  <a href="/condiciones/">Condiciones</a>\n    </footer>'],
]));
await write('index.html', index);
await write('tienda/index.html', html(await read('extensiones.html')));
await write('extensiones/index.html', html(await read('extensions.html')));
await write('extensions.css', rewrite(await read('extensions.css'), [['url(/fonts/', 'url(' + base + 'fonts/']]));
await write('listas/index.html', index);
for (const route of ['sala', 'amigos', 'instalar']) {
  await write(route + '/index.html', html(await read(route + '.html')));
}
await write('style.css', rewrite(await read('style.css'), [['url(/fonts/', 'url(' + base + 'fonts/']]));
await write('app.js', rewrite(await read('app.js'), [
  ["'/icons.svg#", "'" + base + 'icons.svg#'],
  ["'/images/", "'" + base + 'images/'],
  ["'/sala#", "'" + base + 'sala/#'],
  ["'/listas'", "'" + base + "listas/'"],
  ["'/?q='", "'" + base + "?q='"],
  [": '/');", ": '" + base + "');"],
  ["navigate('/')", "navigate('" + base + "')"],
]));
// Keep the canonical invitation format and the profile handler on Vercel.
// A room code only travels in the fragment and is removed when consumed.
await write('invite.js', rewrite(await read('invite.js'), [
  ["'', '/sala'", "'', '" + base + "sala/'"],
  ["location.assign('/u/'", "location.assign(origin + '/u/'"],
]));
await write('links.js', rewrite(await read('links.js'), [
  ["host + '/sala#',", "host + '/sala#',\n    host + '" + base + "sala/#',\n    host + '" + base + "sala#',\n    host + '" + base + "#',"],
]));
console.log('GitHub Pages → ' + out);

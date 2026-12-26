import { createHash } from 'node:crypto';
import { copyFile, mkdir, readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';

const repo = 'SkContreras/eri';
const base = 'https://raw.githubusercontent.com/' + repo + '/main';
const action = 'sameeri://extensiones/' + repo;
const types = { bangumi: 'Anime', manga: 'Manga', fikushon: 'Novela' };
const langs = { es: 'Español', en: 'Inglés', all: 'Multilingüe' };
const escape = value => value.replaceAll('&', '&amp;').replaceAll('<', '&lt;')
  .replaceAll('>', '&gt;').replaceAll('"', '&quot;');

export async function buildExtensions(root, out) {
  const index = JSON.parse(await readFile(join(root, 'index.json'), 'utf8'));
  const icons = join(out, 'images', 'extensions');
  await mkdir(icons, { recursive: true });
  await copyFile(join(root, 'assets/community/c0.webp'), join(out, 'images/train.webp'));
  const seen = new Set();
  const cards = [];
  for (const { package: id, nsfw, name, author, version, lang, type, url, sha256 } of index) {
    if (![undefined, false, 'false'].includes(nsfw) || id === 'eriopenanimation') continue;
    if (!/^[a-zA-Z0-9][a-zA-Z0-9._-]{0,127}$/.test(id) || id.includes('..') ||
        seen.has(id.toLowerCase()) || !Object.hasOwn(types, type) ||
        url !== base + '/extensions/' + id + '.js') throw Error('Invalid extension ' + id);
    seen.add(id.toLowerCase());
    const script = await readFile(join(root, 'extensions', id + '.js'));
    if (createHash('sha256').update(script).digest('hex') !== sha256)
      throw Error('Update index.json before publishing ' + id);
    await copyFile(join(root, 'icons/extensions', id + '.png'), join(icons, id + '.png'));
    cards.push(`<article class="extension" data-type="${type}" data-id="${id}">
      <div class="ext-header">
        <img width="52" height="52" src="/images/extensions/${id}.png" alt="" />
        <div><h2>${escape(name)}</h2><p>${escape(author)} · ${escape(version)}</p></div>
      </div>
      <div class="ext-details"><span>${types[type]}</span>${escape(langs[lang] ?? lang)}</div>
      <div class="ext-actions">
        <a class="button add" href="${action}/${id}/${sha256}" aria-label="Añadir a Eri, ${escape(name)}">
          <svg class="icon" aria-hidden="true"><use href="/icons.svg#plus" /></svg>Añadir a Eri
        </a>
        <button type="button" class="copy" data-url="${url}" aria-label="Copiar enlace de ${escape(name)}" title="Copiar enlace del archivo">
          <svg class="icon" aria-hidden="true"><use href="/icons.svg#copy" /></svg>
        </button>
      </div>
    </article>`);
  }
  if (!cards.length) throw Error('Empty extension catalog');
  const file = join(out, 'extensiones.html');
  const template = await readFile(file, 'utf8');
  await writeFile(file, template.replaceAll('{{repository}}', action)
    .replaceAll('{{index}}', base + '/index.json').replaceAll('{{count}}', String(cards.length))
    .replace('{{cards}}', () => cards.join('\n')));
}

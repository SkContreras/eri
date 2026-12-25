import { mkdir, cp, writeFile, rm, copyFile } from 'node:fs/promises';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
import { buildExtensions } from './build_extensions.mjs';
import { page } from './invite/lib/page.js';

const root = fileURLToPath(new URL('../../', import.meta.url));
const out = join(root, 'build', 'eri-web');
const files = join(root, 'tools', 'watch_party', 'invite');
const assets = join(root, 'assets', 'community');
const to = (name) => join(out, 'images', name);
await rm(out, { force: true, recursive: true });
await mkdir(to(''), { recursive: true });
await cp(files, out, { recursive: true });
await Promise.all([
  writeFile(join(out, 'sala.html'), page('room')),
  writeFile(join(out, 'amigos.html'), page('friends')),
  copyFile(join(assets, 'welcome.webp'), to('welcome.webp')),
  copyFile(join(assets, 'c1.webp'), to('city.webp')),
  copyFile(join(assets, 'a2.webp'), to('shark.webp')),
]);
await buildExtensions(root, out);
// Provide JPEG previews for messaging clients that do not render WebP.
for (const [source, format, size, quality] of [
  [to('welcome.webp'), 'invite.jpg', '1200x', '86'],
  [to('city.webp'), 'friends.jpg', '960x', '88'],
  [join(root, 'assets', 'icon', 'sameeri.png'), 'eri.png', '96x96', '92'],
]) {
  execFileSync('magick', [source, '-resize', size, '-strip', '-quality', quality, to(format)]);
}
console.log('Eri web → ' + out);

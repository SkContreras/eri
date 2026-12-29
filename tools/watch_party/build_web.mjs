import { createHash } from 'node:crypto';
import { readFile, mkdir, cp, writeFile, rm, copyFile } from 'node:fs/promises';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { join } from 'node:path';
import { buildExtensions } from './build_extensions.mjs';
import { installation } from './invite/lib/install.js';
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
  writeFile(join(out, 'instalar.html'), installation(process.env.ERI_DISCORD_READY !== '0')),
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
// Publish inert text downloads only. Verify the exact bytes from this checkout.
await copyFile(join(assets, 'c0.webp'), to('coast.webp'));
const packages = join(out, 'packages');
await mkdir(packages);
const catalog = JSON.parse(await readFile(join(root, 'index.json'), 'utf8'));
for (const { package: id, sha256 } of catalog) {
  if (!/^[a-z0-9][a-z0-9._-]{0,99}$/i.test(id)) throw Error('Invalid package');
  const bytes = await readFile(join(root, 'extensions', id + '.js'));
  if (createHash('sha256').update(bytes).digest('hex') !== sha256) throw Error('Digest: ' + id);
  await writeFile(join(packages, id + '.txt'), bytes);
  await copyFile(join(root, 'icons', 'extensions', id + '.png'), join(packages, id + '.png'));
}
await writeFile(join(packages, 'index.json'), JSON.stringify(catalog));
console.log('Eri web → ' + out);

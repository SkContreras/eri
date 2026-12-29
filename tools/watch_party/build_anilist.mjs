import { createHash } from 'node:crypto';
import { mkdir, readFile, writeFile } from 'node:fs/promises';
import { join } from 'node:path';

// Make the fragment scrubber available in the first response, even on a
// slow connection. Hash exactly the source the browser parses (LF endings).
export async function buildAniList(siteRoot) {
  const read = async name => (await readFile(new URL('./anilist/' + name, import.meta.url), 'utf8'))
    .replace(/\r\n?/g, '\n');
  let html = await read('index.html');
  for (const [tag, file, marker] of [
    ['script', 'return.js', '<script src="./return.js"></script>'],
    ['style', 'return.css', '<link rel="stylesheet" href="./return.css">'],
  ]) {
    const source = await read(file);
    const policy = tag + "-src 'self'";
    if (!html.includes(marker) || !html.includes(policy) ||
        source.toLowerCase().includes('</' + tag)) {
      throw new Error('Invalid AniList template for ' + tag);
    }
    const hash = createHash('sha256').update(source).digest('base64');
    html = html.replace(policy, tag + "-src 'sha256-" + hash + "'")
      .replace(marker, () => '<' + tag + '>' + source + '</' + tag + '>');
  }
  await mkdir(join(siteRoot, 'anilist'), {recursive: true});
  await writeFile(join(siteRoot, 'anilist/index.html'), html);
}

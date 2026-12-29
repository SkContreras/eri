// Local-only preview of the same static files, rewrites, headers and function.
import { readFile } from 'node:fs/promises';
import { createServer } from 'node:http';
import { fileURLToPath } from 'node:url';
import { join, extname } from 'node:path';
import { GET } from './invite/api/profile.js';
import { GET as share } from './invite/api/share.js';

const out = fileURLToPath(new URL('../../build/eri-web/', import.meta.url));
const config = JSON.parse(await readFile(join(out, 'vercel.json')));
const port = Number(process.env.PORT || 4318);
const types = {
  '.txt': 'text/plain',
  '.json': 'application/json',
  '.js': 'text/javascript',
  '.css': 'text/css',
  '.html': 'text/html',
  '.svg': 'image/svg+xml',
  '.webp': 'image/webp',
  '.png': 'image/png',
  '.jpg': 'image/jpeg',
  '.woff2': 'font/woff2',
};
createServer(async (req, res) => {
  try {
    const url = new URL(req.url, 'http://127.0.0.1:' + port);
    const path = url.pathname;
    for (const header of config.headers[0].headers) res.setHeader(header.key, header.value);
    if (req.method !== 'GET' && req.method !== 'HEAD') {
      res.writeHead(405).end();
      return;
    }
    const content = path.startsWith('/post/') || path.startsWith('/anime/') || path === '/api/share';
    if (content || path.startsWith('/u/') || path === '/api/profile') {
      const page = await (content ? share : GET)(new Request(url));
      page.headers.forEach((value, key) => res.setHeader(key, value));
      res.writeHead(page.status).end(await page.text());
      return;
    }
    const rewrite = config.rewrites.find((x) => x.source === path)?.destination;
    const file = rewrite || (path === '/' ? '/index.html' : path);
    if (!/^\/[\w./-]+$/.test(file) || file.includes('..') || !Object.hasOwn(types, extname(file)))
      throw Error();
    const data = await readFile(join(out, file));
    res.setHeader('Content-Type', types[extname(file)]);
    res.end(data);
  } catch {
    res.writeHead(404).end('Página no encontrada');
  }
}).listen(port, '127.0.0.1', () => console.log('http://127.0.0.1:' + port));

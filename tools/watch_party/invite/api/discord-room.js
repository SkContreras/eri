import { exchange } from '../lib/directory.js';

const headers = {
  'Cache-Control': 'private, no-store',
  'X-Content-Type-Options': 'nosniff',
  'Referrer-Policy': 'no-referrer',
};
const fail = status => new Response(null, { status, headers });

// Only the app redeems a signed ticket. No CORS, arbitrary guild lookup,
// URL parameters, request logging, or redirects to other services.
export async function POST(request) {
  if (request.method !== 'POST' || request.headers.has('origin') ||
      new URL(request.url).search || !request.body ||
      !/^text\/plain(?:;|$)/i.test(request.headers.get('content-type') ?? '') ||
      Number(request.headers.get('content-length')) > 160) return fail(400);
  try {
    const parts = [];
    let size = 0;
    for await (const chunk of request.body) {
      if ((size += chunk.byteLength) > 160) return fail(413);
      parts.push(chunk);
    }
    const data = exchange(Buffer.concat(parts).toString('utf8'));
    return data ? Response.json(data, { headers }) : fail(403);
  } catch { return fail(400); }
}

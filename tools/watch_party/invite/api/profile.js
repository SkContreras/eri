import { page } from '../lib/page.js';
import { profileName } from '../links.js';

// Preview the public alias only. Never query the social graph or expose a
// member's profile, photo or even account existence to crawlers.
export function GET(request) {
  const url = new URL(request.url);
  const path = /^\/u\/([^/]+)\/?$/.exec(url.pathname);
  const raw = path?.[1] ?? url.searchParams.get('alias') ?? '';
  const safe = /^[a-zA-Z0-9_]{3,24}$/.test(raw) ? profileName(raw) : null;
  return new Response(page('profile', safe), {
    status: safe ? 200 : 404,
    headers: {
      'Content-Type': 'text/html; charset=utf-8',
      'Cache-Control': 'private, no-store',
      'X-Robots-Tag': 'noindex, nofollow',
      'Referrer-Policy': 'no-referrer',
    },
  });
}

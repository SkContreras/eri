import { createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { apikey, origin } from '../cloud.js';
import { guildTicket, lobbyMode } from '../links.js';

// Discord's authenticated guild_id is the only source of directory identity.
// Neither it nor the durable host key appears on the public realtime channel.
const digest = (key, text) => createHmac('sha256', key).update(text).digest('base64url');
function same(a, b) {
  return typeof a === 'string' && /^[\w-]{43}$/.test(a) &&
    timingSafeEqual(Buffer.from(a), Buffer.from(b));
}
const now = () => Math.floor(Date.now() / 1000);
const lifetime = 600;
function rootKey() {
  const value = process.env.ERI_DISCORD_DIRECTORY_KEY;
  return /^[0-9a-f]{64}$/.test(value ?? '') ? Buffer.from(value, 'hex') : null;
}

export function guildDirectory(guildId) {
  const root = rootKey();
  if (!root || typeof guildId !== 'string' || !/^[1-9]\d{16,19}$/.test(guildId)) return null;
  const suffix = guildId.slice(-4);
  const tag = digest(root, 'guild:' + guildId);
  const prefix = ['ERIG1', suffix, now() + lifetime, tag].join('.');
  return {
    suffix,
    ticket: prefix + '.' + digest(root, 'link:' + prefix),
    key: Buffer.from(digest(root, 'host:' + tag), 'base64url'),
  };
}

// Only a short-lived, private link can be exchanged. The durable key goes
// directly to the desktop's credential store, never to the browser.
export function exchange(ticket) {
  const root = rootKey();
  if (!root || !guildTicket(ticket)) return null;
  const [, suffix, expires, tag, signature] = ticket.split('.');
  if (Number(expires) < now() || Number(expires) > now() + lifetime ||
      !same(signature, digest(root, 'link:' + ticket.slice(0, -44)))) return null;
  return { suffix, key: digest(root, 'host:' + tag) };
}

export function probe(key) {
  const id = randomBytes(16).toString('base64url');
  return {
    topic: 'realtime:eri-guild-v1-' + digest(key, 'channel'),
    payload: { id, proof: digest(key, 'query:' + id) },
  };
}

export function listing(key, nonce, packet) {
  if (!packet || packet.id !== nonce || typeof packet.entry !== 'string' ||
      !/^[\w-]{1,512}$/.test(packet.entry) ||
      !same(packet.proof, digest(key, 'room:' + nonce + ':' + packet.entry))) return null;
  try {
    const data = JSON.parse(Buffer.from(packet.entry, 'base64url').toString('utf8'));
    if (!Array.isArray(data) || data.length !== 4) return null;
    const [code, title, episode, people] = data;
    const mode = typeof code === 'string' && lobbyMode(code);
    if (!mode || typeof title !== 'string' || !title.trim() ||
        Buffer.byteLength(title) > 120 ||
        /[:][/][/]|www\.|^[\/\\]|[?&]\w+=|ERI(?:[DG]?1|2)\.|[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/i.test(title) ||
        !(episode == null || Number.isInteger(episode) && episode > 0 && episode <= 99999) ||
        !Number.isInteger(people) || people < 1 || people >= 11) return null;
    const label = title.replace(/[\\*_~\x60|<>\[\]@#]/g, '').trim();
    if (!label) return null;
    return { code, title: label, episode, people, approval: mode === 'R' };
  } catch { return null; }
}

// No stored index, room history, bearer invite, account name or background
// worker. Query the hosts once per interaction and discard the nonce on close.
export function discover(key, Socket = WebSocket) {
  const { topic, payload } = probe(key);
  const address = new URL('/realtime/v1/websocket', origin);
  address.protocol = 'wss:';
  address.search = new URLSearchParams({ apikey, vsn: '1.0.0' });
  return new Promise((resolve, reject) => {
    const ws = new Socket(address.href);
    const rooms = new Map();
    let ref = 0, sent = false, confirmed = false, finished = false, collect;
    const timeout = setTimeout(() => finish(confirmed), 1850);
    function finish(ok) {
      if (finished) return;
      finished = true;
      clearTimeout(collect);
      clearTimeout(timeout);
      try { ws.close(); } catch {}
      if (ok) resolve([...rooms.values()].sort((a,b) => a.code.localeCompare(b.code)));
      else reject(new Error('Directory unavailable'));
    }
    function send(event, data) {
      ws.send(JSON.stringify({ topic, event, payload: data, ref: String(++ref), join_ref: '1' }));
    }
    ws.onerror = ws.onclose = () => finish(false);
    ws.onopen = () => {
      if (finished) return;
      send('phx_join', { config: {
        broadcast: { ack: true, self: false }, presence: { enabled: false },
        postgres_changes: [], private: false,
      } });
    };
    ws.onmessage = event => {
      if (finished || typeof event.data !== 'string' || event.data.length > 2048) return;
      try {
        const msg = JSON.parse(event.data);
        if (msg.topic !== topic) return;
        if (msg.event === 'phx_close' || msg.event === 'phx_error') return finish(false);
        if (msg.event === 'phx_reply') {
          if (msg.payload?.status !== 'ok') return finish(false);
          if (!sent && msg.ref === '1') {
            sent = true;
            send('broadcast', { event: 'discover', type: 'broadcast', payload });
          } else if (sent && msg.ref === '2' && !confirmed) {
            confirmed = true;
            collect = setTimeout(() => finish(true), 850);
          }
        } else if (sent && msg.event === 'broadcast' && msg.payload?.event === 'room') {
          const item = listing(key, payload.id, msg.payload.payload);
          if (item) rooms.set(item.code, item);
          if (rooms.size >= 40) finish(true);
        }
      } catch { /* Ignore malformed realtime frames. */ }
    };
  });
}

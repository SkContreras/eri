// Only these actions may leave the browser. Invitations are bearer secrets.
// A room is never sent to the catalogue, analytics or server-side metadata.
export const origin = 'https://eri-watch-party.vercel.app';
export const releases = 'https://github.com/SkContreras/eri/releases/latest';
export const store = 'https://apps.microsoft.com/detail/9nsmfghqb282?hl=es-ES&gl=US';
export const installer = 'https://get.microsoft.com/installer/download/9NSMFGHQB282';

export function profileName(input) {
  let value = String(input ?? '').trim();
  for (const prefix of [origin + '/u/', 'sameeri://u/']) {
    if (value.startsWith(prefix)) {
      value = value.slice(prefix.length);
      break;
    }
  }
  if (value.startsWith('@')) value = value.slice(1);
  if (/^[0-9a-f]{12}$/i.test(value)) return value.toUpperCase();
  return /^[a-z0-9][a-z0-9_]{2,23}$/i.test(value) ? value.toLowerCase() : null;
}

export function roomCode(input, host = origin) {
  let value = String(input ?? '').trim();
  if (value.length > 320) return null;
  const intro = 'Eri Watch Party · ';
  if (value.startsWith(intro)) value = value.slice(intro.length);
  for (const prefix of [
    origin + '/sala#',
    origin + '/#',
    host + '/sala#',
    host + '/eri/sala/#',
    host + '/eri/sala#',
    host + '/eri/#',
    host + '/#',
    'sameeri://sala/',
  ]) {
    if (value.startsWith(prefix)) {
      value = value.slice(prefix.length);
      break;
    }
  }
  // ERID1 contains a temporary public key, never the invitation itself.
  if (lobbyMode(value)) return value;
  return /^ERI2\.[\w-]{32}$/.test(value) ? value : null;
}

export function lobbyMode(code) {
  // Canonical base64url encoding of a 32-byte X25519 public key.
  const match = /^ERID1\.([PR])\.([\w-]{42}[AEIMQUYcgkosw048])$/.exec(code);
  return match && !/^A+$/.test(match[2]) ? match[1] : null;
}

// A pairing ticket is deliberately distinct from any invitation.
export function guildTicket(value) {
  return typeof value === 'string' && value.length === 109 &&
    /^ERIG1\.\d{4}\.[1-9]\d{9}\.[\w-]{43}\.[\w-]{43}$/.test(value);
}

export function animeLink(id, title) {
  if (!/^[1-9]\d{0,7}$/.test(String(id)) || typeof title !== 'string') return null;
  const clean = title.trim().normalize('NFC');
  if (!clean || /:\/\/|[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/.test(clean)) return null;
  const prefix = 'sameeri://anime/' + id + '?q=';
  let encoded = '';
  for (const point of [...clean].slice(0, 130)) {
    const next = encodeURIComponent(point);
    if (prefix.length + encoded.length + next.length > 620) break;
    encoded += next;
  }
  return encoded ? prefix + encoded : null;
}

import { createPublicKey, verify } from 'node:crypto';
import { origin, releases, store } from '../links.js';
import { applicationId, verificationKey } from './discord.js';

import { guildDirectory, discover } from './directory.js';
import { cardDetails, mediaCard } from './media-card.js';

const headers = { 'Cache-Control': 'private, no-store', 'X-Content-Type-Options': 'nosniff' };
const respond = data => Response.json(data, { headers });
const fail = status => new Response(null, { status, headers });
const button = (label, path) => ({
  type: 2, style: 5, label, url: path.startsWith('/') ? origin + path : path,
});
const download = button('Instalar Eri', '/instalar');
const room = button('Abrir salas', '/sala');
const row = (...components) => ({ type: 1, components });
const reply = (content, components, embeds = [], update = false) => respond({
  type: update ? 7 : 4,
  data: { ...(update ? {} : { flags:64 }), allowed_mentions: { parse: [] },
    content, components, embeds },
});
const privateReply = (content, ...buttons) => reply(content, [row(...buttons)]);
const pageButton = (label, page, style = 2) => ({
  type: 2, style, label, custom_id: 'eri:salas:' + page,
});

async function rooms(body, read, page = 0) {
  const update = body.type === 3;
  if (!body.guild_id) return privateReply(
    'Usa **/eri sala** dentro de un servidor para ver sus salas o vincularlo con Eri. ' +
    'Si tienes una invitación privada, abre el enlace o pégalo en Eri.', room, download);
  const guild = guildDirectory(body.guild_id);
  if (!guild) return privateReply('El directorio no está disponible. Puedes entrar desde la actividad del anfitrión.', room, download);
  const bind = button('Vincular servidor', '/sala#' + guild.ticket);
  let list;
  try { list = await read(guild.key); } catch { /* Keep the pairing action usable offline. */ }
  const count = list?.length ?? 0;
  const pages = Math.max(1, Math.ceil(count / 4));
  page = Math.min(page, pages - 1);
  const offset = page * 4;
  const current = list?.slice(offset, offset + 4) ?? [];
  const label = count ? (count === 1 ? '1 sala activa' : count + ' salas activas') :
    list ? 'Sin salas activas' : 'No se pudo consultar el servidor';
  const description = current.length ? current.map((item, i) =>
    '**' + (offset + i + 1) + '. ' + item.title + '**' + (item.episode ? ' · Ep. ' + item.episode : '') +
    '\n' + (item.approval ? 'Con solicitud' : 'Pública') + '   ·   ' + item.people + '/11 personas'
  ).join('\n\n') : list
    ? 'Todavía no hay salas abiertas con lugares disponibles. Puedes crear una desde Watch Party en Eri.'
    : 'Pulsa **Actualizar** para volver a buscar salas o abre la actividad del anfitrión.';
  const controls = [
    ...(page > 0 ? [pageButton('Anterior', page - 1)] : []),
    pageButton('Actualizar', page, 1),
    ...(page + 1 < pages ? [pageButton('Siguiente', page + 1)] : []),
    bind, download,
  ];
  const links = current.map((item,i) => button(
    (offset + i + 1) + (item.approval ? ' · Solicitar unirse' : ' · Unirse'), '/sala#' + item.code));
  return reply('', [...(links.length ? [row(...links)] : []), row(...controls)], [{
    author: { name: 'Watch Party   ·   Servidor •' + guild.suffix },
    title: label, color: 0x9274f9, description,
    fields: [{ name: 'Para anfitriones',
      value: 'Vincula este servidor una vez. Al elegir **Pública** o **Con solicitud** en Eri, tu sala aparecerá aquí. Las privadas quedan ocultas.' }],
    footer: { text: (pages > 1 ? 'Página ' + (page+1) + ' de ' + pages + '   ·   ' : '') +
      'El enlace de vinculación dura 10 min. No lo compartas.' },
  }], update);
}
const help = () => privateReply(
  'Usa **/eri anime** para abrir una ficha o **/eri episodio** para elegir el número. ' +
  'En un servidor, usa **/eri sala** para unirte a una sala o solicitar acceso. ' +
  'Para publicar tus salas, pulsa **Vincular servidor** y elige su visibilidad en Watch Party.',
  button('Explorar anime', '/'), room, download,
);

const validTitle = value => typeof value === 'string' && value.trim().length >= 2 &&
  value.length <= 90 && !/ERI(?:[DG]?1|2)\.|:\/\/|www\.|[\\\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/i.test(value);

function choice(row) {
  const title = row?.title?.romaji || row?.title?.english || row?.title?.native;
  if (row?.isAdult !== false || !Number.isInteger(row.id) || row.id < 1 ||
      row.id > 99999999 || typeof title !== 'string' ||
      !title.trim() || /ERI(?:[DG]?1|2)\.|:\/\/|[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/.test(title)) return null;
  const year = Number.isInteger(row.seasonYear) ? ' · ' + row.seasonYear : '';
  const name = Array.from(title.trim()).slice(0, 45).join('') + year;
  return { name, value: 'al:' + row.id, id: row.id, title: [...title.trim()].slice(0, 120).join(''), card: cardDetails(row) };
}

// Cache only public catalogue rows by ID. Never record typed searches, Discord
// users, interaction tokens, server IDs, or private room invitations.
const catalogue = new Map();
async function lookup(input, fetcher) {
  const id = /^al:([1-9]\d{0,7})$/.exec(input)?.[1];
  const cached = id && catalogue.get(Number(id));
  if (cached && cached.expires > Date.now()) return [cached.item];
  const fields = 'id title { romaji english native } isAdult seasonYear format episodes genres ' +
    'description(asHtml:false) coverImage { large extraLarge color } bannerImage';
  const query = id
    ? 'query($id:Int!){Media(id:$id,type:ANIME,isAdult:false){' + fields + '}}'
    : 'query($term:String!){Page(page:1,perPage:6){media(search:$term,type:ANIME,isAdult:false,sort:SEARCH_MATCH){' + fields + '}}}';
  try {
    const result = await fetcher('https://graphql.anilist.co/', {
      method: 'POST', headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
      redirect: 'error', signal: AbortSignal.timeout(1300),
      body: JSON.stringify({ query, variables: id ? { id: Number(id) } : { term: input } }),
    });
    if (!result.ok) return [];
    const { data } = await result.json();
    const rows = id ? [data?.Media] : data?.Page?.media;
    const items = rows.slice(0, 6).map(choice).filter(x => x && (!id || x.id === Number(id)));
    for (const item of items) {
      if (catalogue.size >= 160) catalogue.delete(catalogue.keys().next().value);
      catalogue.set(item.id, { item, expires: Date.now() + 5 * 60_000 });
    }
    return items;
  } catch { return []; }
}

function mediaButton(item, episode) {
  const path = '/anime/' + item.id + (episode ? '/' + episode : '') + '?q=';
  let query = '';
  for (const point of [...item.title].slice(0, 130)) {
    const next = encodeURIComponent(point);
    if (origin.length + path.length + query.length + next.length + '&abrir=1'.length > 512) break;
    query += next;
  }
  return button(episode ? 'Ver episodio ' + episode : 'Ver anime', path + query + '&abrir=1');
}

async function dispatch(body, fetcher, read) {
  if (body.type === 1) return respond({ type: 1 });
  if (body.type === 3 && body.application_id === applicationId && body.data?.component_type === 2) {
    const page = /^eri:salas:([0-9])$/.exec(body.data.custom_id);
    if (!page || !body.guild_id || !(body.message?.flags & 64)) return fail(400);
    return rooms(body, read, Number(page[1]));
  }
  if (![2, 4].includes(body.type) || body.data?.name !== 'eri' ||
      body.application_id !== applicationId) return fail(400);
  const sub = body.data.options?.[0];
  const inputs = Array.isArray(sub?.options) ? sub.options : [];
  const title = inputs.find(entry => entry?.name === 'anime')?.value;
  const episode = inputs.find(entry => entry?.name === 'numero')?.value;
  const media = ['anime', 'episodio'].includes(sub?.name);
  if (body.type === 4) {
    const items = media && validTitle(title) && title.trim().length >= 3
      ? await lookup(title.trim(), fetcher) : [];
    return respond({ type: 8, data: { choices: items.map(({ name, value }) => ({ name, value })) } });
  }
  if (sub?.name === 'sala') return rooms(body, read);
  if (sub?.name === 'instalar') return privateReply(
    'Elige tu sistema. En Windows puedes usar el instalador web oficial de Microsoft.',
    button('Descargar Eri', '/instalar'), button('Microsoft Store', store), button('Linux', releases),
  );
  const numbered = sub?.name === 'episodio';
  if (!media || !validTitle(title) ||
      (numbered && (!Number.isInteger(episode) || episode < 1 || episode > 99999))) return help();
  const input = title.trim();
  const results = await lookup(input, fetcher);
  const item = results[0];
  if (!item) return privateReply(
    'No encontré una coincidencia. Busca el título en el catálogo o vuelve a probar con una sugerencia.',
    button('Buscar en Eri', input.startsWith('al:') ? '/' : '/?q=' + encodeURIComponent(input)), download,
  );
  const buttons = [...(numbered ? [mediaButton(item, episode)] : []), mediaButton(item), download];
  const card = await mediaCard(item, buttons[0].url, numbered ? episode : null, fetcher);
  return reply(results.length > 1 ? 'Primera coincidencia. Elige una sugerencia para precisar la serie.' : '',
    [row(...buttons)], [card]);
}

export function interactions(publicKey = verificationKey, fetcher = fetch, read = discover) {
  const key = createPublicKey({ format: 'jwk', key: {
    kty: 'OKP', crv: 'Ed25519', x: Buffer.from(publicKey, 'hex').toString('base64url'),
  } });
  return async request => {
    if (request.method !== 'POST') return fail(405);
    const timestamp = request.headers.get('X-Signature-Timestamp');
    const signature = request.headers.get('X-Signature-Ed25519');
    if (!/^\d{10}$/.test(timestamp ?? '') || Math.abs(Date.now() / 1000 - Number(timestamp)) > 300 ||
        !/^[a-fA-F0-9]{128}$/.test(signature ?? '')) return fail(401);
    // Discord signs the original bytes. Parse JSON only after authentication.
    if (Number(request.headers.get('content-length')) > 65536) return fail(413);
    const chunks = [];
    let size = 0;
    if (!request.body) return fail(401);
    for await (const chunk of request.body) {
      size += chunk.byteLength;
      if (size > 65536) return fail(413);
      chunks.push(chunk);
    }
    const bytes = Buffer.concat(chunks);
    if (!verify(null, Buffer.concat([Buffer.from(timestamp), bytes]), key, Buffer.from(signature, 'hex')))
      return fail(401);
    try {
      const body = JSON.parse(bytes.toString('utf8'));
      if (body?.application_id !== undefined && body.application_id !== applicationId) return fail(401);
      return await dispatch(body, fetcher, read);
    } catch { return fail(400); }
  };
}

// Discord fetches the images directly. Autocomplete caches only catalogue data
// and never downloads artwork or requests translations for unselected titles.
const genres = new Map(Object.entries({
  Action: 'Acción', Adventure: 'Aventura', Comedy: 'Comedia', Drama: 'Drama',
  Fantasy: 'Fantasía', Horror: 'Terror', Mecha: 'Mecha', Music: 'Música',
  Mystery: 'Misterio', Psychological: 'Psicológico', Romance: 'Romance',
  'Sci-Fi': 'Ciencia ficción', 'Slice of Life': 'Vida cotidiana', Sports: 'Deportes',
  Supernatural: 'Sobrenatural', Thriller: 'Suspenso', 'Mahou Shoujo': 'Magia',
}));
const entities = { amp:'&', lt:'<', gt:'>', quot:'"', apos:"'", nbsp:' ', hellip:'…', mdash:'—', rsquo:'’' };
const plain = value => String(value ?? '').replace(/[\\*_~\x60|<>\[\]@#]/g, '')
  .replace(/[\u0000-\u001f\u007f\u200b-\u200f\u202a-\u202e\u2066-\u2069\s]+/g,' ').trim();
function synopsis(value) {
  if (typeof value !== 'string') return '';
  const text = plain(value.slice(0, 12000)
    .replace(/&(#x[\da-f]+|#\d+|[a-z]{2,8});/gi, (_, ref) => {
      if (!ref.startsWith('#')) return entities[ref] ?? ' ';
      const n = Number(ref.slice(1).replace(/^x/i, '0x'));
      return n > 0 && n <= 0x10ffff && !(n >= 0xd800 && n <= 0xdfff) ? String.fromCodePoint(n) : ' ';
    })
    .replace(/~![\s\S]*?(?:!~|$)|\|\|[\s\S]*?(?:\|\||$)/g, ' ')
    .replace(/<[^>]{0,500}>/g,' ')
    .replace(/\((?:Source|Fuente):[\s\S]*$/i,'')
    .replace(/\[([^\]]*)\]\([^)]+\)/g,'$1')
    .replace(/(?:\w+:\/\/|www\.|discord\.gg\/|ERI(?:[DG]?1|2)\.)\S+/gi,' '));
  if (text.length <= 500) return text;
  const start = [...text].slice(0,480).join('');
  const end = start.lastIndexOf('. ');
  return end > 290 ? start.slice(0, end + 1) : start.replace(/\s+\S*$/,'').trimEnd() + '…';
}

const artwork = value => typeof value === 'string' && value.length <= 320 &&
  /^https:\/\/s4?\.anilist\.co\/[\w/-]+\.(?:png|jpe?g|webp)$/i.test(value) ? value : null;
const backup = (path, size) => typeof path === 'string' && /^\/[\w-]{1,100}\.(?:jpg|png)$/.test(path)
  ? 'https://image.tmdb.org/t/p/' + size + path : null;
const normalize = name => typeof name === 'string' ? name.normalize('NFKC').toLowerCase()
  .replace(/[^\p{Letter}\p{Number}]/gu,'') : '';

export function cardDetails(row) {
  const names = Array.isArray(row.genres) ? row.genres.map(g => genres.get(g)).filter(Boolean).slice(0,3) : [];
  const format = row.format === 'MOVIE' ? 'Película' : { TV:'Serie', ONA:'ONA', TV_SHORT:'Serie corta',
    SPECIAL:'Especial', OVA:'OVA' }[row.format];
  const year = Number.isInteger(row.seasonYear) && row.seasonYear > 1900 && row.seasonYear < 2200 ? row.seasonYear : null;
  const count = Number.isInteger(row.episodes) && row.episodes > 1 && row.episodes <= 99999
    ? row.episodes + ' episodios' : null;
  return {
    subtitle: [format, year, count, ...names].filter(Boolean).join('  ·  '),
    native: typeof row.title?.native === 'string' ? row.title.native.slice(0,180) : '',
    kind: row.format === 'MOVIE' ? 'movie' : ['TV','TV_SHORT','ONA'].includes(row.format) ? 'tv' : null,
    year, synopsis: synopsis(row.description),
    cover: artwork(row.coverImage?.extraLarge) || artwork(row.coverImage?.large),
    banner: artwork(row.bannerImage),
    color: /^#[\da-f]{6}$/i.test(row.coverImage?.color ?? '')
      ? parseInt(row.coverImage.color.slice(1), 16) : 0xa68afa,
  };
}

// Search by original catalogue title only. Never send the typed Discord query
// or user/server identifiers. Ambiguous year/format matches keep AniList data.
async function spanish(card, fetcher) {
  const token = process.env.TMDB_READ_TOKEN;
  if (!token || process.env.ERI_TMDB_ENABLED !== '1' || !card.kind ||
      !card.year || !normalize(card.native) || /:\/\/|[\u0000-\u001f]/.test(card.native)) return null;
  const film = card.kind === 'movie';
  const url = new URL('https://api.themoviedb.org/3/search/' + card.kind);
  url.search = new URLSearchParams({ query: card.native, language:'es-MX', include_adult:'false',
    [film ? 'year' : 'first_air_date_year']: String(card.year) });
  try {
    const resp = await fetcher(url.href, {
      headers: { Authorization: 'Bearer ' + token, Accept: 'application/json' },
      signal: AbortSignal.timeout(720), redirect:'error', cache:'no-store',
    });
    if (!resp.ok) { await resp.body?.cancel(); return null; }
    const { results } = await resp.json();
    const matches = results.filter(row => row.adult === false && row.genre_ids?.includes(16) &&
      (film ? row.release_date : row.first_air_date)?.startsWith(card.year + '-') &&
      normalize(film ? row.original_title : row.original_name) === normalize(card.native));
    if (matches.length !== 1) return null;
    const match = matches[0];
    return {
      synopsis: synopsis(match.overview),
      banner: backup(match.backdrop_path, 'w1280'),
      cover: backup(match.poster_path, 'w500'),
    };
  } catch { return null; }
}

export async function mediaCard(item, url, episode, fetcher) {
  const card = item.card;
  // A selected public title is cached for five minutes by AniList ID.
  card.translation ??= spanish(card, fetcher);
  const es = await card.translation;
  const cover = card.cover || es?.cover;
  const banner = card.banner || es?.banner;
  const description = es?.synopsis || card.synopsis;
  const tmdb = es?.synopsis || (!card.banner && banner) || (!card.cover && cover);
  const title = plain(item.title) || 'Anime de AniList';
  return {
    title, url, color: card.color,
    ...(episode ? { author: { name: 'Episodio ' + episode } } : {}),
    description: [card.subtitle && '**' + card.subtitle + '**', description ||
      'Sinopsis aún no disponible. Abre la ficha para consultar los detalles.'].filter(Boolean).join('\n\n'),
    ...(cover ? { thumbnail:{ url:cover } } : {}),
    ...(banner ? { image:{ url:banner } } : {}),
    footer: { text: 'Eri   •   AniList' + (tmdb ? ' · TMDB' : '') },
  };
}

export const hasOwn = (object, key) => Object.prototype.hasOwnProperty.call(object, key);

export const genres = Object.freeze({
  Action: 'Acción',
  Adventure: 'Aventura',
  Comedy: 'Comedia',
  Drama: 'Drama',
  Fantasy: 'Fantasía',
  Horror: 'Terror',
  Music: 'Música',
  Mystery: 'Misterio',
  Psychological: 'Psicológico',
  Romance: 'Romance',
  'Sci-Fi': 'Ciencia ficción',
  'Slice of Life': 'Vida cotidiana',
  Sports: 'Deportes',
  Supernatural: 'Sobrenatural',
  Thriller: 'Suspenso',
  Mecha: 'Mecha',
  'Mahou Shoujo': 'Chicas mágicas',
});
export const sections = {
  trending: 'Tendencias',
  popular: 'Populares',
  airing: 'En emisión',
  movies: 'Películas',
  picks: 'Selección de Eri',
};
export const perPage = 24;
const media =
  'id isAdult title { romaji english } genres seasonYear format episodes averageScore description(asHtml:false) coverImage { extraLarge large } bannerImage';
const browse =
  'query ($page:Int!,$size:Int!,$search:String,$genre:String,$format:MediaFormat,$status:MediaStatus,$sort:[MediaSort],$ids:[Int]) { Page(page:$page,perPage:$size){pageInfo{hasNextPage} media(type:ANIME,isAdult:false,search:$search,genre:$genre,format:$format,status:$status,sort:$sort,id_in:$ids){' +
  media +
  '} } }';
const lists =
  'query ($page:Int!,$size:Int!,$user:String!,$filter:MediaListStatus!) { Page(page:$page,perPage:$size){pageInfo{hasNextPage} mediaList(userName:$user,type:ANIME,status:$filter,sort:UPDATED_TIME_DESC){ media {' +
  media +
  '} } } }';

export const validId = (id) => Number.isInteger(id) && id > 0 && id <= 99999999;
export function posterUrl(url) {
  if (typeof url !== 'string' || url.length > 420) return null;
  return /^https:\/\/(?:s4|s)\.anilist\.co\/file\/anilistcdn\/media\/anime\/(?:cover\/(?:large|medium|small)|banner)\/[\w.-]+\.(?:jpe?g|png|webp|avif)$/i.test(
    url,
  )
    ? url
    : null;
}
const labels = {
  MOVIE: 'Película',
  TV: 'Serie',
  TV_SHORT: 'Serie corta',
  SPECIAL: 'Especial',
  OVA: 'OVA',
  ONA: 'ONA',
  MUSIC: 'Música',
};
const clean = (value) =>
  typeof value === 'string'
    ? value
        .replace(/[\x00-\x1f\u202a-\u202e\u2066-\u2069]/g, ' ')
        .replace(/\s+/g, ' ')
        .trim()
    : '';

export function record(raw) {
  if (!raw || !validId(raw.id) || raw.isAdult !== false) return null;
  const romaji = clean(raw.title?.romaji),
    english = clean(raw.title?.english);
  if (!(romaji || english)) return null;
  const score = raw.averageScore;
  const description = clean(raw.description)
    .replace(/<[^>]+>/g, '')
    .replace(/\[.+?\]\(.+?\)/g, '')
    .replace(/\(Source:.+?\)/gi, '')
    .replace(/&amp;/g, '&')
    .replace(/&quot;/g, '"')
    .replace(/&#(?:039|39);/g, "'")
    .replace(/&lt;/g, '<')
    .replace(/&gt;/g, '>')
    .trim();
  return {
    id: raw.id,
    title: english || romaji,
    search: romaji || english,
    year: Number.isInteger(raw.seasonYear) ? raw.seasonYear : null,
    score: Number.isInteger(score) && score > 0 && score <= 100 ? (score / 10).toFixed(1) : null,
    format: hasOwn(labels, raw.format) ? labels[raw.format] : 'Anime',
    episodes: Number.isInteger(raw.episodes) && raw.episodes > 0 ? raw.episodes : null,
    genres: Array.isArray(raw.genres) ? raw.genres.filter((g) => hasOwn(genres, g)) : [],
    cover: posterUrl(raw.coverImage?.extraLarge) ?? posterUrl(raw.coverImage?.large),
    banner: posterUrl(raw.bannerImage),
    summary:
      descriptions.get(raw.id) ||
      (description.length > 470 ? description.slice(0, 465).trim() + '…' : description),
    language: descriptions.has(raw.id) ? 'es' : 'en',
  };
}

// A small editorial selection stays visible if the catalogue service is down.
// The bookmark list stores IDs only. These notes are original to Eri.
const picks = [
  [
    154587,
    'Frieren: Beyond Journey’s End',
    'Sousou no Frieren',
    2023,
    28,
    ['Adventure', 'Drama', 'Fantasy'],
    'bx154587-qQTzQnEJJ3oB.jpg',
    'Después de derrotar al rey demonio, la elfa Frieren vuelve sobre los pasos de su antiguo grupo. Para entender a los amigos que dejó atrás tendrá que aprender a prestar atención al presente.',
  ],
  [
    101922,
    'Demon Slayer: Kimetsu no Yaiba',
    'Kimetsu no Yaiba',
    2019,
    26,
    ['Action', 'Adventure', 'Fantasy'],
    'bx101922-WBsBl0ClmgYL.jpg',
    'Tanjiro sale en busca de una forma de devolver la humanidad a su hermana Nezuko. Su viaje lo conduce a una orden de cazadores y a un entrenamiento que pondrá a prueba a los dos.',
  ],
  [
    140960,
    'SPY×FAMILY',
    'SPY×FAMILY',
    2022,
    12,
    ['Comedy', 'Action', 'Slice of Life'],
    'bx140960-Kb6R5nYQfjmP.jpg',
    'Loid necesita una familia de mentira para completar su misión. Solo Anya, que puede leer la mente, sabe hasta qué punto sus nuevos padres son expertos en guardar secretos.',
  ],
  [
    21519,
    'Your Name.',
    'Kimi no Na wa.',
    2016,
    1,
    ['Drama', 'Romance', 'Supernatural'],
    'bx21519-SUo3ZQuCbYhJ.png',
    'Mitsuha y Taki despiertan en el cuerpo del otro, a cientos de kilómetros de distancia. Dejarse notas es la única forma de seguir con sus vidas mientras descubren qué los une.',
  ],
  [
    1,
    'Cowboy Bebop',
    'Cowboy Bebop',
    1998,
    26,
    ['Action', 'Adventure', 'Drama', 'Sci-Fi'],
    'bx1-GCsPm7waJ4kS.png',
    'En el Bebop casi nunca hay suficiente dinero para cenar. Entre una recompensa y otra, su peculiar tripulación recorre un sistema solar al ritmo del jazz.',
  ],
  [
    1535,
    'DEATH NOTE',
    'DEATH NOTE',
    2006,
    37,
    ['Mystery', 'Psychological', 'Thriller'],
    'bx1535-kUgkcrfOrkUM.jpg',
    'Un cuaderno con un poder extraordinario enfrenta a un estudiante brillante y a un detective en una partida en la que nadie quiere revelar su nombre.',
  ],
  [
    21,
    'ONE PIECE',
    'ONE PIECE',
    1999,
    null,
    ['Adventure', 'Action', 'Comedy', 'Fantasy'],
    'bx21-ELSYx3yMPcKM.jpg',
    'Luffy reúne una tripulación para encontrar el legendario tesoro de los piratas. Cada isla trae una historia nueva y otra razón para seguir navegando.',
  ],
  [
    164,
    'La princesa Mononoke',
    'Mononoke-hime',
    1997,
    1,
    ['Adventure', 'Drama', 'Fantasy'],
    'bx164-ySuGzCWVw2cL.jpg',
    'El viaje de Ashitaka lo lleva al centro de una disputa entre una ciudad que vive del hierro y los guardianes del bosque. Allí conoce a San, una joven criada por lobos.',
  ],
  [
    16498,
    'Attack on Titan',
    'Shingeki no Kyojin',
    2013,
    25,
    ['Action', 'Drama', 'Mystery'],
    'bx16498-buvcRTBx4NSm.jpg',
    'Las murallas eran todo lo que Eren conocía. Cuando dejan de ser un refugio seguro, él y sus amigos deciden buscar respuestas fuera de ellas.',
  ],
  [
    20954,
    'Una voz silenciosa',
    'Koe no Katachi',
    2016,
    1,
    ['Drama', 'Romance', 'Slice of Life'],
    'bx20954-sYRfE5jQRtSB.jpg',
    'Años después de haber lastimado a una compañera de primaria, Shoya aprende lengua de señas y la busca para pedirle perdón.',
  ],
  [
    21459,
    'My Hero Academia',
    'Boku no Hero Academia',
    2016,
    13,
    ['Action', 'Adventure', 'Comedy'],
    'bx21459-nYh85uj2Fuwr.jpg',
    'Izuku sueña con entrar en la mejor escuela de héroes del país. En una sociedad donde casi todos nacen con un don, él tendrá que demostrar su vocación sin uno.',
  ],
  [
    106286,
    'El tiempo contigo',
    'Tenki no Ko',
    2019,
    1,
    ['Drama', 'Romance', 'Supernatural'],
    'bx106286-5COcpd0J9VbL.png',
    'En un Tokio donde la lluvia no da tregua, Hodaka conoce a una chica capaz de despejar las nubes y juntos emprenden un negocio poco común.',
  ],
];
const descriptions = new Map(picks.map((item) => [item[0], item[7]]));
export const selection = picks.map(([id, title, search, year, episodes, genres, file]) =>
  record({
    id,
    title: { english: title, romaji: search },
    seasonYear: year,
    episodes,
    genres,
    isAdult: false,
    format: episodes === 1 ? 'MOVIE' : 'TV',
    coverImage: {
      extraLarge: 'https://s4.anilist.co/file/anilistcdn/media/anime/cover/large/' + file,
    },
  }),
);

export function selectionFor({ section, genre, term = '', ids = [] }) {
  const text = term.toLowerCase();
  return selection.filter(
    (item) =>
      (section !== 'saved' || ids.includes(item.id)) &&
      (section !== 'movies' || item.format === 'Película') &&
      (!genre || item.genres.includes(genre)) &&
      (!text || (item.title + ' ' + item.search).toLowerCase().includes(text)),
  );
}

export async function catalogue(
  { section, genre = '', term = '', ids = [], page = 1, user = '', filter = 'CURRENT' },
  signal,
  request = fetch,
) {
  if (section === 'picks') return { items: selectionFor({ section, genre, term }), more: false };
  const saved = section === 'saved';
  if (saved && !ids.length) return { items: [], more: false };
  const list = section === 'public';
  const variables = { page, size: perPage };
  if (list) {
    if (!user.trim() || user.length > 40) throw new Error('user');
    variables.user = user.trim();
    variables.filter = filter;
  } else {
    variables.sort = [
      term ? 'SEARCH_MATCH' : section === 'trending' ? 'TRENDING_DESC' : 'POPULARITY_DESC',
    ];
    if (genre && hasOwn(genres, genre)) variables.genre = genre;
    if (term) variables.search = term.slice(0, 90);
    if (section === 'movies') variables.format = 'MOVIE';
    if (section === 'airing') variables.status = 'RELEASING';
    if (saved) {
      variables.page = 1;
      variables.ids = ids.slice((page - 1) * perPage, page * perPage).filter(validId);
      if (!variables.ids.length) return { items: [], more: false };
    }
  }
  const response = await request('https://graphql.anilist.co/', {
    method: 'POST',
    headers: { 'Content-Type': 'application/json', Accept: 'application/json' },
    credentials: 'omit',
    referrerPolicy: 'no-referrer',
    cache: 'no-store',
    signal,
    body: JSON.stringify({ query: list ? lists : browse, variables }),
  });
  if (!response.ok)
    throw new Error(
      response.status === 429
        ? 'rate'
        : list && [400, 404].includes(response.status)
          ? 'user'
          : 'unavailable',
    );
  const data = (await response.json())?.data?.Page;
  const rows = list ? data?.mediaList : data?.media;
  if (!Array.isArray(rows)) throw new Error(list ? 'user' : 'unavailable');
  const items = rows.map((row) => record(list ? row?.media : row)).filter(Boolean);
  if (saved) {
    const rank = new Map(variables.ids.map((id, index) => [id, index]));
    items.sort((a, b) => rank.get(a.id) - rank.get(b.id));
  }
  return { items, more: saved ? ids.length > page * perPage : data.pageInfo?.hasNextPage === true };
}

import { catalogue, genres, selection } from '../catalog.js';

// Keep a small per-instance cache. Different episodes, languages and link
// captions for one anime share a single request using only its public ID.
export function createAnimeLookup(request = fetch, now = Date.now) {
  const cache = new Map();
  const pending = new Map();
  let resumeAt = 0;

  async function query(url, options) {
    const response = await request(url, { ...options, redirect: 'error' });
    if (response.status === 429) {
      const delay = Number(response.headers.get('retry-after')) || 60;
      resumeAt = Math.max(resumeAt, now() + Math.min(300, Math.max(30, delay)) * 1000);
    }
    return response;
  }

  return async (id) => {
    const hit = cache.get(id);
    if (hit?.until > now()) return hit.item;
    if (pending.has(id)) return pending.get(id);
    const fallback = selection.find((row) => row.id === id);
    if (now() < resumeAt || pending.size >= 8) return hit?.item ?? fallback;

    const lookup = catalogue({ section: 'saved', ids: [id] }, AbortSignal.timeout(2500), query)
      .then(({ items }) => items.find((row) => row.id === id))
      .catch(() => hit?.item ?? fallback)
      .then((item) => {
        cache.delete(id);
        if (cache.size >= 256) cache.delete(cache.keys().next().value);
        cache.set(id, { item, until: now() + (item ? 3600000 : 30000) });
        return item;
      })
      .finally(() => pending.delete(id));
    pending.set(id, lookup);
    return lookup;
  };
}

export function animeDescription(item) {
  if (!item) return 'Abre la ficha del anime en Sameeri para ver los episodios y las fuentes.';
  return [
    item.format,
    item.year,
    item.episodes && (item.episodes === 1 ? '1 episodio' : item.episodes + ' episodios'),
    ...item.genres.slice(0, 3).map((g) => genres[g]),
    item.score && '★ ' + item.score + '/10',
  ].filter(Boolean).join(' · ');
}

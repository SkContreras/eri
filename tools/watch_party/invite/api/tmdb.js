// Optional application-level TMDB access. Never accept a caller-provided URL,
// credential, header or redirect. No request logging or shared response cache.
const headers = {
  'Cache-Control': 'private, no-store',
  'X-Content-Type-Options': 'nosniff',
};
const fail = status => Response.json({error: 'unavailable'}, {status, headers});
const number = (v, max) => Number.isInteger(v) && v > 0 && v <= max;
const params = {
  language: v => typeof v === 'string' && /^[a-z]{2,3}(-[A-Za-z]{2,4})?$/.test(v),
  query: v => typeof v === 'string' && v.trim() && v.length <= 220 && !/[\u0000-\u001f]/.test(v),
  page: v => number(v, 500),
  include_adult: v => v === false,
  with_companies: v => number(v, 2147483647),
  with_genres: v => v === 16,
  year: v => number(v, 2200) && v >= 1800,
  first_air_date_year: v => number(v, 2200) && v >= 1800,
  include_image_language: v => typeof v === 'string' && /^[a-z]{2,3},en,ja,null$/.test(v),
};
function endpoint(payload) {
  if (!payload || Object.keys(payload).sort().join(',') !== 'path,query') return;
  const {path, query} = payload;
  if (typeof path !== 'string' || path.length > 90 || !query ||
      typeof query !== 'object' || Array.isArray(query)) return;
  const allowed = new Set(['language']);
  let append;
  if (/^search\/(multi|tv|movie)$/.test(path)) {
    if (!Object.hasOwn(query,'query')) return;
    for (const k of ['query','include_adult','page','year','first_air_date_year']) allowed.add(k);
  } else if (/^discover\/(tv|movie)$/.test(path)) {
    if (!Object.hasOwn(query,'with_companies') || query.with_genres !== 16) return;
    for (const k of ['with_companies','with_genres','include_adult']) allowed.add(k);
  } else if (/^(movie|tv)\/[1-9]\d{0,9}$/.test(path)) {
    append = 'credits,images,alternative_titles';
  } else if (/^person\/[1-9]\d{0,9}$/.test(path)) {
    append = 'combined_credits';
  } else if (/^(movie|tv)\/[1-9]\d{0,9}\/images$/.test(path)) {
    allowed.add('include_image_language');
  } else if (path !== 'configuration' &&
      !/^(movie|tv)\/[1-9]\d{0,9}\/(videos|translations|similar|recommendations)$/.test(path) &&
      !/^tv\/[1-9]\d{0,9}\/season\/\d{1,4}(\/(videos|translations))?$/.test(path)) return;
  const target = new URL('https://api.themoviedb.org/3/' + path);
  for (const [k,v] of Object.entries(query)) {
    if (k === 'append_to_response' ? (!append || v !== append) :
        (!allowed.has(k) || !params[k](v))) return;
    target.searchParams.set(k, String(v));
  }
  if (allowed.has('include_adult')) target.searchParams.set('include_adult','false');
  return target;
}

// A local burst cap complements the project's edge rate limit. Instances
// do not share memory, so this is not a project-wide quota.
let windowStart = 0, used = 0;
export async function POST(request) {
  const token = process.env.TMDB_READ_TOKEN;
  if (!token || process.env.ERI_TMDB_ENABLED !== '1') return fail(503);
  if (!/^application\/json(?:;|$)/i.test(request.headers.get('content-type') ?? '') ||
      request.headers.has('origin') || new URL(request.url).search ||
      Number(request.headers.get('content-length')) > 4096) return fail(400);
  let target;
  try {
    const reader = request.body.getReader();
    const parts = [];
    let bytes = 0;
    while (true) {
      const {done, value} = await reader.read();
      if (done) break;
      if ((bytes += value.length) > 4096) {
        await reader.cancel();
        return fail(413);
      }
      parts.push(value);
    }
    target = endpoint(JSON.parse(await new Blob(parts).text()));
  } catch { return fail(400); }
  if (!target) return fail(400);
  const now = Date.now();
  if (now - windowStart > 10000) { windowStart = now; used = 0; }
  if (++used > 90) return fail(429);
  try {
    const response = await fetch(target, {
      headers: {Authorization: 'Bearer ' + token, Accept: 'application/json'},
      signal: AbortSignal.timeout(4800), redirect:'error', cache:'no-store',
    });
    if (!response.ok) {
      await response.body?.cancel();
      return fail([404,429].includes(response.status) ? response.status : 502);
    }
    const data = await response.json();
    if (!data || typeof data !== 'object' || Array.isArray(data)) return fail(502);
    return Response.json(data,{headers});
  } catch { return fail(502); }
}

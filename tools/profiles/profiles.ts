// The client sends a derived access capability, never its decryption key.
// The project key identifies the app. The capability authorizes one vault.
const limit = 2097152;
const maxBody = limit + 512;

export async function profileInput(value: unknown) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) return null;
  const {token, action, revision, sealed=null} = value as Record<string,unknown>;
  if (typeof token !== 'string' || !/^[a-zA-Z0-9_-]{43}$/.test(token) ||
      typeof action !== 'string' || !['read','create','write','erase'].includes(action) ||
      typeof revision !== 'number' || !Number.isSafeInteger(revision) || revision < 0 ||
      (action === 'create' && revision !== 0) ||
      (action !== 'read' && action !== 'create' && revision === 0)) return null;
  if (action === 'create' || action === 'write') {
    if (typeof sealed !== 'string' || sealed.length < 40 || sealed.length > limit ||
        sealed.length % 4 !== 0 || !/^[a-zA-Z0-9+/]+={0,2}$/.test(sealed)) return null;
  } else if (sealed !== null) return null;
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(token));
  const hash = Array.from(new Uint8Array(digest), x => x.toString(16).padStart(2,'0')).join('');
  return {p_handle:hash,p_action:action,p_revision:revision,p_sealed:sealed};
}
function reply(status: string, code: number) {
  return Response.json({status},{status:code,headers:{'cache-control':'no-store'}});
}
export async function handle(request: Request) {
  if(request.method !== 'POST') return reply('invalid',405);
  if(!request.body || Number(request.headers.get('content-length'))>maxBody) return reply('invalid',413);
  try {
    const keys = JSON.parse(Deno.env.get('SUPABASE_PUBLISHABLE_KEYS') || '{}');
    const key = request.headers.get('apikey');
    if (!key || !Object.values(keys).includes(key)) return reply('denied',401);
    const reader = request.body.getReader();
    const decoder = new TextDecoder();
    let size = 0, raw = '';
    while (true) {
      const part = await reader.read();
      if (part.done) break;
      size += part.value.length;
      if (size>maxBody) { await reader.cancel(); return reply('invalid',413); }
      raw += decoder.decode(part.value,{stream:true});
    }
    let args;
    try { args=await profileInput(JSON.parse(raw + decoder.decode())); }
    catch { return reply('invalid',400); }
    if (!args) return reply('invalid',400);
    const secret = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') || '{}').default;
    if(!secret) return reply('unavailable',503);
    const url = Deno.env.get('SUPABASE_URL') + '/rest/v1/rpc/eri_profile_exchange';
    const result = await fetch(url,{
      method:'POST', redirect:'error', headers:{apikey:secret,'Content-Type':'application/json'},
      body:JSON.stringify(args), signal:AbortSignal.timeout(7000),
    });
    if (!result.ok) return reply('unavailable',503);
    return Response.json(await result.json(),{headers:{'Cache-Control':'no-store'}});
  } catch { return reply('unavailable',503); }
}
if(typeof Deno!=='undefined') Deno.serve(handle);

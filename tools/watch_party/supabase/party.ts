// Only the publishable project key and the client's own session capability
// reach the app. Never emit credentials, a room code or the request body in logs.
const valid = (s: unknown): s is string => typeof s === 'string' && /^[A-Za-z0-9_-]{32}$/.test(s);
const hash = async (s: string) => new Uint8Array(
  await crypto.subtle.digest('SHA-256', new TextEncoder().encode(s)));
const hex = (b: Uint8Array) => Array.from(b, x => x.toString(16).padStart(2,'0')).join('');
const fields = new Set(['e','p','d','a','r']);
const actions = new Set(['host','join','state','sync','leave']);

export async function partyInput(value: unknown) {
  if (!value || typeof value !== 'object') return null;
  const {action, room, token, frame=null, delay=0} = value as Record<string,unknown>;
  if (typeof action !== 'string' || !actions.has(action) || !valid(room) || !valid(token)
    || typeof delay !== 'number' || !Number.isInteger(delay) || delay < 0 || delay > 1200) return null;
  const member = await hash(token);
  const derived = btoa(String.fromCharCode(...member.slice(0,24))).replaceAll('+','-').replaceAll('/','_');
  if ((action === 'host' || action === 'state') && room !== derived) return null;
  if (frame !== null) {
    if (room !== derived || typeof frame !== 'object' || Object.keys(frame).some(k => !fields.has(k))) return null;
    const {e,p,d,a,r} = frame as Record<string,unknown>;
    if (!valid(e) || typeof p !== 'number' || !Number.isInteger(p) || p < 0 ||
        typeof d !== 'number' || !Number.isInteger(d) || d <= 0 || d > 86400000 ||
        p > d || typeof a !== 'boolean' || typeof r !== 'number' || !Number.isFinite(r) ||
        r < 0.25 || r > 3) return null;
  }
  const {badge,v,trip=null,ready=null,pending=null} = value as Record<string,unknown>;
  if(badge!=null && (!Array.isArray(badge)||badge.length!==2||typeof badge[0]!=='string'||
    !badge[0].trim()||Array.from(badge[0]).length>32||/[\u0000-\u001f\u007f\u202a-\u202e\u2066-\u2069]/.test(badge[0])||
    !Number.isInteger(badge[1])||badge[1]<0||badge[1]>5))return null;
  if((trip!==null||ready!==null)&&v!==2)return null;
  if(trip!==null){
    if(room!==derived||typeof trip!=='object'||Object.keys(trip).length!==2)return null;
    const {id,box}=trip as Record<string,unknown>;
    if(!valid(id)||typeof box!=='string'||!/^[A-Za-z0-9_-]{40,1024}$/.test(box))return null;
  }
  if(ready!==null&&(room===derived||!valid(ready)))return null;
  if(pending!==null&&(v!==2||room===derived||ready!==null||!valid(pending)))return null;
  const flow=v===2?{p_badge:badge??null,p_trip:trip,p_ready:pending===null?ready:'!'+pending}:badge!==undefined?{p_badge:badge}:{};
  return {...flow,p_action:action,p_room:hex(await hash(room)),p_member:hex(member),p_frame:frame,p_delay:delay};
}

function answer(status: string, code: number) {
  return Response.json({status},{status:code,headers:{'Cache-Control':'no-store'}});
}

export async function handle(request: Request) {
  if (request.method !== 'POST') return answer('invalid',405);
  if (!request.body || Number(request.headers.get('content-length')) > 2048) return answer('invalid',400);
  try {
    const allowed = JSON.parse(Deno.env.get('SUPABASE_PUBLISHABLE_KEYS') || '{}');
    const key = request.headers.get('apikey');
    if (!key || !Object.values(allowed).includes(key)) return answer('denied',401);
    const reader = request.body.getReader();
    const buffer = new Uint8Array(2048);
    let size = 0;
    while (true) {
      const {value,done} = await reader.read();
      if (done) break;
      if (size + value.length > buffer.length) {
        await reader.cancel();
        return answer('invalid',400);
      }
      buffer.set(value, size);
      size += value.length;
    }
    let data;
    try {
      data = await partyInput(JSON.parse(new TextDecoder().decode(buffer.subarray(0, size))));
    } catch (_) {
      return answer('invalid',400);
    }
    if (!data) return answer('invalid',400);
    const secret = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') || '{}').default;
    if (!secret) return answer('unavailable',503);
    const response = await fetch(Deno.env.get('SUPABASE_URL') + ('p_trip' in data ? '/rest/v1/rpc/eri_party_flow' : 'p_badge' in data ? '/rest/v1/rpc/eri_party_roster':'/rest/v1/rpc/eri_party_exchange'), {
      method: 'POST', headers:{'Content-Type':'application/json','apikey':secret},
      body: JSON.stringify(data), signal: AbortSignal.timeout(4500), redirect: 'error',
    });
    if (!response.ok) return answer('unavailable',503);
    return Response.json(await response.json(),{headers:{'Cache-Control':'no-store'}});
  } catch (_) {
    return answer('unavailable',503);
  }
}

if (typeof Deno !== 'undefined') Deno.serve(handle);

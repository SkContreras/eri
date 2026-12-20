// Same Supabase project and PKCE flow as AccountLogin on desktop.
// Keep the browser session tab-local. Never persist OAuth provider tokens.
const origin = 'https://dowlhrdalbgfyjymtbmn.supabase.co';
const apikey = 'sb_publishable_NwGy-AvRCXQPomXd6j3yrw_5oAo5Owb';
const slot = 'eri.account.v1';
const proof = slot + '.pkce';
const b64 = bytes => btoa(String.fromCharCode(...bytes)).replaceAll('+','-').replaceAll('/','_').replace(/=+$/, '');
let session, refreshing;
export const signedIn = () => !!session;
export const identity = () => session?.email || 'Cuenta de Eri';

const base = new URL('.',import.meta.url);
export const site = name => new URL(name + (name && base.pathname !== '/' ? '/' : ''), base);
export function restore() {
  try { session = JSON.parse(sessionStorage.getItem(slot) || 'null'); }
  catch { session = null; }
}
export async function login(provider, back = '') {
  if (!['google','discord'].includes(provider)) throw Error('provider');
  const verifier = b64(crypto.getRandomValues(new Uint8Array(32)));
  const challenge = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier));
  const target = new URL('/auth/v1/authorize', origin);
  target.search = new URLSearchParams({
    provider, redirect_to: site('extensiones').href,
    code_challenge: b64(new Uint8Array(challenge)), code_challenge_method: 's256',
  });
  sessionStorage.setItem(proof, JSON.stringify({verifier, back, until: Date.now() + 600000}));
  location.assign(target);
}
async function post(path, data, token) {
  const headers = {apikey, 'Content-Type':'application/json'};
  if (token) headers.Authorization = 'Bearer ' + token;
  const result = await fetch(origin + path, {
    method:'POST', headers, body:JSON.stringify(data), cache:'no-store', redirect:'error',
    signal:AbortSignal.timeout(15000), credentials:'omit',
  });
  if (!result.ok) {
    if ([401,403].includes(result.status) || (path.includes('refresh_token') && result.status === 400)) {
      clear();
      throw Error('login');
    }
    throw Error('offline');
  }
  return result.status === 204 ? null : result.json();
}
function save(data) {
  if (!data?.user?.id || !data.access_token || !data.refresh_token || !(data.expires_in>0)) throw Error('login');
  session = {uid:data.user.id,access:data.access_token, refresh:data.refresh_token, email:data.user.email,
    until:Date.now()+data.expires_in*1000};
  sessionStorage.setItem(slot, JSON.stringify(session));
}
export async function start() {
  const params = new URLSearchParams(location.search);
  if (params.has('code') || params.has('error') || location.hash) {
    history.replaceState(null, '', location.pathname);
    const pending = JSON.parse(sessionStorage.getItem(proof) || 'null');
    sessionStorage.removeItem(proof);
    const code = params.get('code');
    if (params.has('error') || !pending || pending.until < Date.now() ||
        params.getAll('code').length !== 1 || !/^[\w-]{16,256}$/.test(code)) throw Error('login');
    save(await post('/auth/v1/token?grant_type=pkce', {auth_code:code,code_verifier:pending.verifier}));
    if (pending.back === 'home' || pending.back === 'lists') {
      location.replace(site(pending.back === 'lists' ? 'listas' : ''));
      return;
    }
  } else {
    restore();
  }
}
function clear() {
  session = null;
  sessionStorage.removeItem(slot);
  window.dispatchEvent(new Event("eri-signout"));
}
export async function logout() {
  const token = session?.access;
  clear();
  if (token) await post('/auth/v1/logout?scope=local', {}, token);
}
export const exchange = (changes = {}) => call('eri_account_state', changes);
export const library = (changes = {}) => call('eri_library_state', changes);
export const owner = () => session?.uid;
async function call(rpc, changes) {
  if (!session) throw Error('login');
  if (session.until < Date.now() + 90000) {
    const old = session;
    refreshing ??= post('/auth/v1/token?grant_type=refresh_token', {refresh_token:old.refresh})
      .then(data => { if (session === old) save(data); })
      .finally(() => { refreshing = null; });
    await refreshing;
  }
  if (!session) throw Error('login');
  const current = session;
  const state = await post('/rest/v1/rpc/'+rpc, changes, current.access);
  if (session !== current) throw Error('login');
  if (state?.status !== 'ok') throw Error(state?.status === 'conflict' ? 'conflict' : 'offline');
  return state;
}

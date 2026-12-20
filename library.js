import * as account from './account.js';
import { catalogue, perPage, posterUrl, validId } from './catalog.js';
import { acceptStyle } from './settings.js';

// Wire format shared with ProfileKey and EriReplica. Only the session can
// retrieve the seed. Neither decrypted rows nor the key go to web storage.
const encoder = new TextEncoder();
const textLimit = 2097152;
const clearLimit = 24 * 1024 * 1024;
const decode = text => Uint8Array.from(atob(text), c => c.charCodeAt(0));
async function derive(seed) {
  if (!/^[\w-]{43}$/.test(seed)) throw Error('invalid');
  const material = await crypto.subtle.importKey('raw',decode(seed.replaceAll('-','+').replaceAll('_','/')+'='),'HKDF',false,['deriveBits']);
  const bytes = await crypto.subtle.deriveBits({name:'HKDF',hash:'SHA-256',salt:new Uint8Array(),
    info:encoder.encode('eri/profile-sync/v1')},material,512);
  return crypto.subtle.importKey('raw',bytes.slice(32),'AES-GCM',false,['encrypt','decrypt']);
}
async function transform(bytes,stream,limit) {
  const reader = new Blob([bytes]).stream().pipeThrough(stream).getReader();
  const chunks = [];
  let length = 0;
  while (true) {
    const {value,done} = await reader.read();
    if (done) break;
    length += value.length;
    if (length>limit) { await reader.cancel(); throw Error('size'); }
    chunks.push(value);
  }
  return new Blob(chunks).arrayBuffer();
}
const params = (iv,revision) => ({name:'AES-GCM',iv,additionalData:encoder.encode('eri-v1/'+revision)});
async function open(key,sealed,revision) {
  if (typeof sealed !== 'string' || sealed.length>textLimit) throw Error('invalid');
  const bytes = decode(sealed);
  const compressed = await crypto.subtle.decrypt(params(bytes.slice(0,12),revision),key,bytes.slice(12));
  const plain = await transform(compressed,new DecompressionStream('gzip'),clearLimit);
  const {v,rows} = JSON.parse(new TextDecoder('utf-8',{fatal:true}).decode(plain));
  if (v !== 1 || !Array.isArray(rows?.profile?.[1])) throw Error('invalid');
  for (const [id,row] of Object.entries(rows)) {
    if (!Array.isArray(row) || row.length!==2 || !Number.isSafeInteger(row[0]) ||
      row[0]<0 || (row[1]!==null && !Array.isArray(row[1]))) throw Error('invalid');
    if (id!=='profile') {
      const parts = JSON.parse(id);
      if (!Array.isArray(parts) || parts.length!==3 || !parts.every(v=>typeof v==='string') ||
        !['f','h','p'].includes(parts[0])) throw Error('invalid');
    }
  }
  return rows;
}
async function seal(key,rows,revision) {
  const plain = encoder.encode(JSON.stringify({v:1,rows}));
  if (plain.length>clearLimit) throw Error('size');
  const compressed = await transform(plain,new CompressionStream('gzip'),textLimit);
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const encrypted = await crypto.subtle.encrypt(params(iv,revision),key,compressed);
  const joined = new Uint8Array(12+encrypted.byteLength);
  joined.set(iv); joined.set(new Uint8Array(encrypted),12);
  let buffer = '';
  for (let i=0;i<joined.length;i+=8192) buffer+=String.fromCharCode(...joined.subarray(i,i+8192));
  const result = btoa(buffer);
  if (result.length>textLimit) throw Error('size');
  return result;
}

const website = id => JSON.stringify(['f','eri.anilist','https://anilist.co/anime/'+id]);
function bookmark(item) {
  return [Date.now(),['bangumi',item.title.slice(0,8192),posterUrl(item.cover)]];
}
let revision = -1, rows, key, queue = Promise.resolve(), epoch = 0;
window.addEventListener('eri-signout',()=>{
  epoch++;
  revision = -1;
  rows = key = undefined;
});
function publish() {
  window.dispatchEvent(new Event('eri-library'));
}
function update(edit) {
  const generation = epoch;
  const check = () => { if (generation!==epoch || !account.signedIn()) throw Error('login'); };
  async function run() {
    for (let tries=0; tries<4; tries++) {
      check();
      const state = await account.library({known:Math.max(revision,0), unlock:!key});
      check();
      acceptStyle(state.appearance,state.revision);
      const secret = key || await derive(state.seed);
      if (!Number.isSafeInteger(state.revision) || state.revision<Math.max(0,revision)) throw Error('invalid');
      const changed = revision !== state.revision;
      const current = !changed ? rows : state.revision ? await open(secret,state.sealed,state.revision)
        : {profile:[0,['Eri',0]]};
      check();
      key = secret;
      const next = edit && {...current};
      if (!edit || !edit(next)) {
        if (changed) { rows = current; revision = state.revision; publish(); }
        return;
      }
      const payload = await seal(secret,next,state.revision+1);
      check();
      try {
        const result = await account.library({known:state.revision,payload});
        check();
        if (result.revision!==state.revision+1) throw Error('invalid');
        rows = next;
        revision = result.revision;
        publish();
        return;
      } catch (e) {
        if (e.message!=='conflict') throw e;
      }
    }
    throw Error('conflict');
  }
  queue = queue.catch(()=>{}).then(run);
  return queue;
}
export const refresh = () => update();
export const ready = () => !!rows;
export const changeFavorite = (item, remove) => update(next => {
  if (!validId(item.id)) throw Error('invalid');
  const id = website(item.id);
  next[id] = remove ? [Date.now(),null] : bookmark(item);
  return true;
});

// Import guest bookmarks once, after a successful write. A deletion already
// recorded by another device wins over an old guest bookmark.
export async function importSaved(ids, known) {
  if (!ids.length) return;
  const generation = epoch;
  const items = new Map(known);
  for (let i=0; i<ids.length; i+=perPage) {
    const batch = ids.slice(i,i+perPage).filter(id=>!items.has(id));
    if (!batch.length) continue;
    try {
      const response = await catalogue({section:'saved',ids:batch},AbortSignal.timeout(6000));
      for (const item of response.items) items.set(item.id,item);
    } catch { /* Preserve the identifier when AniList is unavailable. */ }
  }
  if (generation!==epoch) return;
  await update(next=>{
    let changed = false;
    for (const id of ids.slice().reverse()) {
      if (!validId(id) || website(id) in next) continue;
      next[website(id)] = bookmark(items.get(id) || {id,title:'AniList · '+id});
      changed = true;
    }
    return changed;
  });
}

export function collection() {
  const favorites = [], history = [], progress = new Map(), titles = new Map();
  for (const [id,[time,fields]] of Object.entries(rows || {})) {
    if (!fields || id==='profile') continue;
    const [kind,source,url] = JSON.parse(id);
    if (kind==='p') {
      const episode = JSON.parse(url);
      const [position,duration,complete] = fields;
      if (!(duration>0) || !(position>=0)) continue;
      if (Number.isInteger(episode)) {
        // A canonical episode may also have a source record at the same time.
        const release = JSON.parse(source);
        if (release[0] !== 'canonical-release') continue;
        const scope = fields[4];
        let titleKey;
        if (typeof scope==='string') {
          try {
            const [pkg,,url] = JSON.parse(scope);
            if (pkg && url) titleKey = JSON.stringify([pkg,url]);
          } catch { /* Anonymous progress can still show the episode number. */ }
        }
        const key = titleKey || source;
        if (!progress.has(key) || progress.get(key).time<time) {
          progress.set(key,{time,episode:'Episodio '+episode,canonical:true,
            percent:complete?100:Math.min(100,Math.floor(position*100/duration))});
        }
        continue;
      }
      if (!Array.isArray(episode)) continue;
      if (progress.has(source) && progress.get(source).time > time) continue;
      progress.set(source,{time,episode:episode[1],percent:complete?100:Math.min(100,Math.floor(position*100/duration))});
      continue;
    }
    const titleKey = JSON.stringify([source,url]);
    const webId = source==='eri.anilist' ? Number(/^https:\/\/anilist\.co\/anime\/(\d+)$/.exec(url)?.[1]) : null;
    const [type,title,cover,,,episode,position,duration] = fields;
    const item = {time,title:String(title),type,cover:posterUrl(cover),episode,
      id:validId(webId)?webId:null};
    if (kind==='h' && Number(duration)>0 && Number(position)>=0) {
      item.percent = Math.min(100,Math.floor(Number(position)*100/Number(duration)));
    }
    titles.set(titleKey,item);
    (kind==='h' ? history : favorites).push(item);
  }
  const playing = [];
  const sourceTimes = new Set([...progress.values()].filter(p=>!p.canonical).map(p=>p.time));
  for (const [source,details] of progress) {
    if (details.canonical && sourceTimes.has(details.time)) continue;
    const title = titles.get(source);
    if (title) playing.push({...title,...details});
    else playing.push({title:'Episodio guardado',...details});
  }
  const recent = (a,b)=>b.time-a.time;
  return {saved:favorites.sort(recent), history:history.sort(recent), progress:playing.sort(recent)};
}

import test from 'node:test';
import assert from 'node:assert/strict';
import { generateKeyPairSync, sign } from 'node:crypto';
import { applicationId, command, addDiscord } from './invite/lib/discord.js';
import { interactions } from './invite/lib/interactions.js';
import { installation } from './invite/lib/install.js';
import { GET } from './invite/api/share.js';
import { POST } from './invite/api/discord.js';
import { origin, roomCode, lobbyMode } from './invite/links.js';

const {privateKey, publicKey} = generateKeyPairSync('ed25519');
const key = Buffer.from(publicKey.export({ format:'jwk' }).x, 'base64url').toString('hex');
const now = () => Math.floor(Date.now() / 1000);
function signed(data, time = now(), tail = '') {
  const body = JSON.stringify(data, null, 2);
  const headers = {
    'Content-Type': 'application/json',
    'X-Signature-Timestamp': String(time),
    'X-Signature-Ed25519': sign(null, Buffer.from(time + body), privateKey).toString('hex'),
  };
  return new Request(origin + '/api/discord', { method: 'POST', headers, body: body + tail });
}
const invoke = (name, options = [], type = 2) => ({
  type, application_id: applicationId, data: { name: 'eri', options: [{ name, options, type: 1 }] },
});
const options = (value, number) => [
  { name: 'anime', value, type: 3 }, { name: 'numero', value: number, type: 4 },
];
const all = response => response.data.components[0].components;
const noNetwork = () => assert.fail('Unexpected request');
test('Discord authenticates the exact body and application before accepting commands', async () => {
  const handle = interactions(key, noNetwork);
  assert.deepEqual(await (await handle(signed({type:1}))).json(), {type:1});
  assert.equal((await handle(new Request(origin, {method:'POST'}))).status, 401);
  assert.equal((await handle(new Request(origin))).status, 405);
  assert.equal((await POST(signed({type:1}))).status, 401);
  for (const req of [signed({type:1}, now(), ' '), signed({type:1},now()-400),
      signed({type:1},now()+400), signed({type:1,application_id:'123'})]) {
    assert.equal((await handle(req)).status, 401);
  }
  assert.equal((await handle(signed({type:1,padding:'x'.repeat(66000)}))).status,413);
  assert.equal((await handle(signed({type:2,data:{name:'eri'}}))).status,400);
});
test('commands install only on a user account, require no server permissions, and reply privately',async()=>{
  assert.deepEqual(command.integration_types,[1]);
  assert.deepEqual(command.contexts,[0,1,2]);
  const query = new URL(addDiscord).searchParams;
  assert.equal(query.get('scope'),'applications.commands');
  assert.equal(query.get('client_id'),applicationId);
  assert.equal(query.get('integration_type'),'1');
  const handle = interactions(key,noNetwork);
  for (const name of ['sala','ayuda','instalar']) {
    const response = await handle(signed(invoke(name)));
    const data = await response.json();
    assert.equal(data.type,4);
    assert.equal(data.data.flags,64);
    assert.deepEqual(data.data.allowed_mentions.parse,[]);
    assert.equal(response.headers.get('Cache-Control'),'private, no-store');
    assert.ok(all(data).every(b=>b.style===5 && b.url.startsWith('https://')));
    assert.ok(all(data).some(b=>b.url===origin+'/instalar'));
    if (name==='sala') assert.ok(all(data).some(b=>b.url===origin+'/sala'));
    if (name==='instalar') assert.ok(all(data).some(b=>b.url.includes('9nsmfghqb282')));
  }
});
test('autocomplete excludes adult or incomplete entries, caches public IDs, and opens the exact episode', async()=>{
  let calls = 0;
  const media = { id:154587, isAdult:false, title:{romaji:'Sousou no Frieren'}, seasonYear:2023 };
  const handle = interactions(key,async(url,request)=>{
    calls++;
    assert.equal(url,'https://graphql.anilist.co/');
    assert.deepEqual(JSON.parse(request.body).variables,{term:'Frieren'});
    assert.equal(request.redirect,'error');
    return Response.json({data:{Page:{media:[media,{...media,id:1,isAdult:true},{...media,id:2,isAdult:null}]}}});
  });
  const auto=await (await handle(signed(invoke('anime',options('Frieren'),4)))).json();
  assert.deepEqual(auto,{type:8,data:{choices:[{name:'Sousou no Frieren · 2023',value:'al:154587'}]}});
  for (const [name,part] of [['anime',''],['episodio','/7']]) {
    const result=await (await handle(signed(invoke(name,options('al:154587',7))))).json();
    const path='/anime/154587'+part+'?q=Sousou%20no%20Frieren';
    assert.equal(all(result)[0].url,origin+path);
    assert.equal(result.data.flags,64);
    const page = await GET(new Request(all(result)[0].url)).text();
    assert.ok(page.includes('href="sameeri:/'+path+'"'));
    assert.ok(page.includes('href="/instalar"'));
    if (part) assert.ok(page.includes('href="sameeri://anime/154587?q=Sousou%20no%20Frieren"'));
  }
  assert.equal(calls,1);
});
test('private codes never reach search or command responses, and provider failures stay actionable',async()=>{
  let calls=0;
  const handle=interactions(key,async()=>{calls++;return new Response(null,{status:429});});
  for(const value of ['ERI2.'+'a'.repeat(32),'sameeri://sala/123','https://evil.test']) {
    const response=await handle(signed(invoke('anime',options(value))));
    assert.ok(!(await response.text()).includes(value));
  }
  for(const n of [0,-1,1.5,100000])await handle(signed(invoke('episodio',options('Jujutsu',n))));
  assert.equal(calls,0);
  const result = await (await handle(signed(invoke('anime',options('Jujutsu Kaisen'))))).json();
  assert.equal(calls,1);
  assert.equal(all(result)[0].url,origin+'/?q=Jujutsu%20Kaisen');
});
test('installer comes from Microsoft and only advertises the Discord installer when ready',()=>{
  const html=installation();
  assert.ok(html.includes('https://get.microsoft.com/installer/download/9NSMFGHQB282'));
  assert.ok(html.includes('https://apps.microsoft.com/detail/9nsmfghqb282?hl=es-ES&amp;gl=US'));
  assert.ok(html.includes('https://github.com/SkContreras/eri/releases/latest'));
  assert.doesNotMatch(html,/<script|http-equiv|oauth2\/authorize/i);
  assert.ok(installation(true).includes(addDiscord.replaceAll('&','&amp;')));
});
test('only recognized public room handles can be opened',()=>{
  for(const mode of ['P','R']) {
    const code='ERID1.'+mode+'.'+'a'.repeat(42)+'w';
    assert.equal(lobbyMode(code),mode);
    assert.equal(roomCode(origin+'/sala#'+code),code);
    assert.equal(roomCode('sameeri://sala/'+code),code);
    for(const value of [code+'?x',code.slice(0,-1)+'z',code.slice(1),'https://evil.test/#'+code,
      'ERID1.X.'+code.slice(8),'ERID1.P.'+'A'.repeat(43)])assert.equal(roomCode(value),null);
  }
});

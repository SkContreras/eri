import test from 'node:test';
import assert from 'node:assert/strict';
import { generateKeyPairSync, sign, randomBytes, createHmac } from 'node:crypto';
import { applicationId, command, addDiscord } from './invite/lib/discord.js';
import { interactions } from './invite/lib/interactions.js';
import { guildDirectory, exchange, probe, listing } from './invite/lib/directory.js';
import { POST as redeem } from './invite/api/discord-room.js';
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
    assert.equal(all(result)[0].url,origin+path+'&abrir=1');
    assert.ok(result.data.embeds[0].title.includes('Frieren'));
    assert.equal(result.data.flags,64);
    const page = await (await GET(new Request(all(result)[0].url))).text();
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
  const apk='https://github.com/SkContreras/eri/releases/download/v0.1.31/Eri-0.1.31-Android.apk';
  assert.ok(html.includes('href="'+apk+'"'));
  assert.ok(html.includes('href="'+apk+'.sha256"'));
  assert.ok(html.includes('Android · APK'));
  assert.ok(html.includes('docs/android-mobile.md'));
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

const roomEntry = (n=1) => ({ title:'Prueba de Eri ' + n, episode:n, people:n,
  code:'ERID1.'+(n%2?'P':'R')+'.'+randomBytes(32).toString('base64url'), approval:n%2===0 });
const asGuild = id => ({...invoke('sala'),guild_id:id});
const guildA = '1111111111111111234', guildB = '1111111111111119234';
process.env.ERI_DISCORD_DIRECTORY_KEY = randomBytes(32).toString('hex');
test('only an authenticated guild issues a temporary pairing link with no reusable credentials',async()=>{
  const first=guildDirectory(guildA), second=guildDirectory(guildB);
  assert.ok(first);
  assert.equal(guildDirectory('not-a-server'),null);
  assert.equal(guildDirectory(111),null);
  assert.notDeepEqual(first.key,second.key);
  const post = (ticket, headers={}, path='')=>redeem(new Request(origin+'/api/discord-room'+path,{
    method:'POST',headers:{'Content-Type':'text/plain',...headers},body:ticket,
  }));
  const response=await post(first.ticket);
  assert.equal(response.status,200);
  assert.equal(response.headers.get('Cache-Control'),'private, no-store');
  assert.equal(response.headers.has('access-control-allow-origin'),false);
  const entry=await response.json();
  assert.equal(entry.suffix,'1234');
  assert.equal(entry.key,first.key.toString('base64url'));
  assert.ok(!first.ticket.includes(entry.key) && !first.ticket.includes(guildA));
  assert.equal((await post(first.ticket.replace('1234.','4567.'))).status,403);
  assert.equal((await post(first.ticket,{Origin:origin})).status,400);
  assert.equal((await post(first.ticket,{},'?guild='+guildA)).status,400);
  assert.equal((await post('a'.repeat(200))).status,413);
  assert.equal((await post('ERI2.'+'a'.repeat(32))).status,403);
  const then=Date.now;
  try { Date.now=()=>then()+605000; assert.equal(exchange(first.ticket),null); }
  finally { Date.now=then; }
});
test('directory listings bind a single query and server, accept only public handles and exclude full rooms',()=>{
  const {key}=guildDirectory(guildA);
  const challenge=probe(key);
  const {id}=challenge.payload;
  const entry=roomEntry(2);
  const packet = data=>{
    const value=Buffer.from(JSON.stringify(data)).toString('base64url');
    return { id,entry:value,proof:createHmac('sha256',key).update('room:'+id+':'+value).digest('base64url') };
  };
  const fields=[entry.code,entry.title,entry.episode,entry.people];
  const valid=packet(fields);
  assert.deepEqual(listing(key,id,valid),entry);
  assert.equal(listing(guildDirectory(guildB).key,id,valid),null);
  assert.equal(listing(key,probe(key).payload.id,valid),null);
  assert.equal(listing(key,id,{...valid,entry:'invalid'}),null);
  assert.equal(listing(key,id,{...valid,proof:'☺'.repeat(43)}),null);
  for(const [i,value] of [[0,'ERI2.'+'x'.repeat(32)],[0,'https://example.org'],[1,'https://example.org'],[1,'ERIG1.secret'],[1,'ERI2.test'],[2,-1],[2,1.5],[3,0],[3,11]]) {
    const invalid=fields.slice(); invalid[i]=value;
    assert.equal(listing(key,id,packet(invalid)),null);
  }
});
test('private server commands list current hosts, refresh and paginate without accepting a client guild ID',async()=>{
  const servers=new Map([[guildDirectory(guildA).key.toString('hex'),Array.from({length:6},(_,i)=>roomEntry(i+1))]]);
  let calls=0;
  const handle=interactions(key,noNetwork,async k=>{
    calls++;
    return servers.get(k.toString('hex'))??[];
  });
  const request=async body=>(await handle(signed(body))).json();
  const guild=await request(asGuild(guildA));
  assert.equal(guild.type,4);
  assert.equal(guild.data.flags,64);
  assert.deepEqual(guild.data.allowed_mentions.parse,[]);
  assert.ok(guild.data.embeds[0].title.includes('6 salas'));
  assert.equal(all(guild).length,4);
  assert.match(all(guild)[0].label,/Unirse/);
  assert.match(all(guild)[1].label,/Solicitar/);
  assert.ok(all(guild).every(b=>b.url.startsWith(origin+'/sala#ERID1.')));
  const controls=guild.data.components[1].components;
  const ticket=controls.find(b=>b.label==='Vincular servidor').url.split('#')[1];
  assert.equal(exchange(ticket).suffix,'1234');
  assert.ok(!JSON.stringify(guild).includes(guildA));
  const next={type:3,application_id:applicationId,guild_id:guildA,message:{flags:64},
    data:{component_type:2,custom_id:controls.find(b=>b.label==='Siguiente').custom_id}};
  const update=await request(next);
  assert.equal(update.type,7);
  assert.equal(all(update).length,2);
  assert.ok(update.data.embeds[0].description.includes('Prueba de Eri 5'));
  const other=await request({...next,guild_id:guildB});
  assert.ok(!JSON.stringify(other).includes('ERID1.'));
  assert.ok(other.data.embeds[0].title.includes('Sin salas'));
  const dm=await request(invoke('sala'));
  assert.ok(!JSON.stringify(dm).includes('ERIG1.'));
  assert.equal((await handle(signed({...next,message:{flags:0}}))).status,400);
  assert.equal((await handle(signed({...next,data:{component_type:2,custom_id:'eri:salas:3:'+guildB}}))).status,400);
  assert.equal(calls,3);
  const failed=await (await interactions(key,noNetwork,async()=>{throw Error();})(signed(asGuild(guildA)))).json();
  assert.ok(failed.data.embeds[0].title.includes('No se pudo'));
  assert.ok(all(failed).some(b=>b.label==='Actualizar'));
});
test('selected cards include approved artwork, spoiler-free synopsis, localization and no Discord mentions',async()=>{
  const savedToken=process.env.TMDB_READ_TOKEN, savedFlag=process.env.ERI_TMDB_ENABLED;
  process.env.TMDB_READ_TOKEN='test-only'; process.env.ERI_TMDB_ENABLED='1';
  try {
    let translations=0;
    const row={id:998877,isAdult:false,title:{romaji:'Anime de prueba',native:'新しいアニメ'},
      bannerImage:'https://s4.anilist.co/file/banner/abc-1.jpg',coverImage:{color:'#45a7ef',extraLarge:'https://s4.anilist.co/file/a/1.png'},
      format:'TV',seasonYear:2024,genres:['Fantasy','Drama'],episodes:13,description:'Original synopsis.'};
    const handle=interactions(key, async (url, request)=>{
      if(url==='https://graphql.anilist.co/') return Response.json({data:{Page:{media:[row]}}});
      const parsed=new URL(url); translations++;
      assert.equal(parsed.host,'api.themoviedb.org');
      assert.equal(parsed.searchParams.get('query'),row.title.native);
      assert.equal(parsed.searchParams.get('include_adult'),'false');
      assert.equal(request.redirect,'error');
      return Response.json({results:[{adult:false,genre_ids:[16],first_air_date:'2024-10-01',
        original_name:row.title.native,overview:'<i>Una aventura</i> &amp; magia. ~!secreto!~ @everyone https://example.org'}]});
    });
    await handle(signed(invoke('anime',options('consulta'),4)));
    assert.equal(translations,0);
    for(const name of ['episodio','anime']){
      const result=await (await handle(signed(invoke(name,options('al:998877',5))))).json();
      const embed=result.data.embeds[0];
      assert.equal(embed.title,row.title.romaji);
      assert.equal(embed.url,all(result)[0].url);
      assert.equal(embed.color,0x45a7ef);
      assert.equal(embed.thumbnail.url,row.coverImage.extraLarge);
      assert.equal(embed.image.url,row.bannerImage);
      assert.match(embed.description,/13 episodios.*Fantasía/);
      assert.match(embed.description,/Una aventura & magia/);
      assert.doesNotMatch(embed.description,/secreto|@|<|https:/);
      if(name==='episodio')assert.match(embed.author.name,/5/);
    }
    assert.equal(translations,1);
    const fallback=interactions(key,async url=>url==='https://graphql.anilist.co/'?
      Response.json({data:{Media:{...row,id:998879,coverImage:{large:'https://evil.test/img.jpg'},bannerImage:'file:///tmp/banner.jpg'}}}):
      Response.json({results:[{adult:false,genre_ids:[16],first_air_date:'2023-10-01',original_name:row.title.native,overview:'Wrong year'}]}));
    const show=await (await fallback(signed(invoke('anime',options('al:998879'))))).json();
    const embed=show.data.embeds[0];
    assert.equal(embed.image,undefined);
    assert.equal(embed.thumbnail,undefined);
    assert.match(embed.description,/Original synopsis/);
    assert.doesNotMatch(embed.description,/Wrong year/);
  } finally {
    if(savedToken===undefined)delete process.env.TMDB_READ_TOKEN;else process.env.TMDB_READ_TOKEN=savedToken;
    if(savedFlag===undefined)delete process.env.ERI_TMDB_ENABLED;else process.env.ERI_TMDB_ENABLED=savedFlag;
  }
});

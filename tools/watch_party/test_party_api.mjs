// Node 24 can load this dependency-free TypeScript handler directly.
import assert from 'node:assert/strict';
import test from 'node:test';
import {createHash} from 'node:crypto';
import {partyInput, handle} from './supabase/party.ts';
const token = 'A'.repeat(32);
const room = createHash('sha256').update(token).digest('base64url').slice(0,32);
const frame = {e:'B'.repeat(32),p:8200,d:1400000,a:true,r:1};
const host = {action:'host',room,token,frame,delay:100};
const guest = {action:'join',room,token:'G'.repeat(32)};
test('host and participant credentials never enter the database in clear text',async()=>{
  for(const body of [host,guest]){
    const data = await partyInput(body);
    assert.equal(data.p_room.length,64);
    assert.equal(data.p_member.length,64);
    assert(!JSON.stringify(data).includes(token));
    assert(!JSON.stringify(data).includes(room));
  }
});
test('participants cannot submit controls or a video locator', async()=>{
  for (const body of [
    {...guest,action:'host'}, {...guest,action:'state'}, {...guest,frame},
    {...host,delay:2000}, {...host,action:'other'}, {...host,room:'short'},
    {...host,frame:{...frame,src:'https://example.org/video'}},
    {...host,frame:{...frame,p:-1}}, {...host,frame:{...frame,r:8}}
  ]) assert.equal(await partyInput(body),null);
});
test('Edge passes only the approved fields to the room function',async()=>{
  const original = globalThis.fetch;
  const env = {SUPABASE_URL:'https://example.org', SUPABASE_PUBLISHABLE_KEYS:'{"default":"test-public"}',SUPABASE_SECRET_KEYS:'{"default":"in-memory-fixture"}'};
  globalThis.Deno={env:{get:key=>env[key]}};
  let requests=0;
  globalThis.fetch=async (url,options)=>{
    requests++;
    assert.equal(url,'https://example.org/rest/v1/rpc/eri_party_exchange');
    const data=JSON.parse(options.body);
    assert.deepEqual(data.p_frame,frame);
    assert.equal(data.p_action,'host');
    assert.equal(data.extra,undefined);
    return Response.json({status:'ok',n:1});
  };
  function request(body,key='test-public') {
    const raw=JSON.stringify(body);
    return new Request('https://example.org/functions/v1/party',{method:'POST',
      body:raw,headers:{apikey:key,'Content-Length':String(Buffer.byteLength(raw))}});
  }
  try {
    assert.equal((await handle(request(host,'wrong'))).status,401);
    assert.equal((await handle(request({...guest,action:'state'}))).status,400);
    assert.equal((await handle(request({...host,extra:'ignored'}))).status,200);
    assert.equal(requests,1);
  } finally {
    globalThis.fetch=original;
    delete globalThis.Deno;
  }
});

test('only hosts publish encrypted destinations and only guests acknowledge them',async()=>{
  const trip={id:'W'.repeat(32),box:'A'.repeat(96)};
  assert.deepEqual((await partyInput({...host,v:2,trip})).p_trip,trip);
  assert.equal((await partyInput({...guest,v:2,ready:trip.id})).p_ready,trip.id);
  assert.equal((await partyInput({...guest,v:2,pending:trip.id})).p_ready,'!'+trip.id);
  for(const item of [{...guest,v:2,ready:trip.id,pending:trip.id},{...host,v:2,pending:trip.id},{...guest,v:2,trip},{...host,v:2,ready:trip.id},{...host,trip},
    {...host,v:2,trip:{...trip,video:'url'}},{...host,v:2,trip:{...trip,box:'https://example.org'}}])
    assert.equal(await partyInput(item),null);
});

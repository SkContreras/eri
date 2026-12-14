import assert from 'node:assert/strict';
import test from 'node:test';
import {input} from './hub.ts';
const device='G'.repeat(43),token='T'.repeat(43),ticket='Y'.repeat(43);
test('server receives a different proof per device and never stores raw pairing material',async()=>{
  const data=await input({device,token,ticket,action:'enroll',label:'Linux'});
  assert.equal(data.rpc,'eri_devices');
  assert.equal(data.body.p_handle.length,64);
  assert.equal(data.body.p_args.ticket.length,64);
  for(const secret of [device,token,ticket])assert.equal(JSON.stringify(data).includes(secret),false);
  const other=await input({device:ticket,token,action:'devices'});
  assert.notEqual(other.body.p_device,data.body.p_device);
  assert.equal(await input({token,action:'devices'}),null);
});
test('OAuth accounts have independent contacts and cannot manage library devices',async()=>{
  const oauth=await input({action:'list',token,device},'demo');
  assert.equal(oauth.rpc,'eri_social_action');
  assert.equal(oauth.body.p_device,null);
  assert.notEqual(oauth.body.p_handle,(await input({action:'list',token,device})).body.p_handle);
  assert.equal(await input({action:'devices',token,device},'demo'),null);
});
test('allow-list excludes email, local IP invitations and invalid colors',async()=>{
  const card={action:'enable',name:'Luna',color:0,token,device,email:'demo@example.org'};
  assert.deepEqual((await input(card)).body.p_args,{name:'Luna',color:0});
  assert.equal(await input({...card,color:6}),null);
  assert.equal(await input({...card,action:'invite',target:'A'.repeat(12),room:'ws://127.0.0.1'}),null);
});

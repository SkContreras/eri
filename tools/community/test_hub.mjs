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

test('private cards accept only display data, alias and resized image bytes',async()=>{
  const edit={action:'edit',revision:0,v:2,name:'Luna ひ',alias:'luna_88',bio:'Una serie más',favorites:['A','B'],avatar:'a2',cover:'c1',discoverable:false};
  const valid=await input({...edit,email:'x',actor:'x'},'demo');
  assert.equal(valid.rpc,'eri_community');
  assert.equal(valid.body.p_args.name,'Luna ひ');
  assert(!('email' in valid.body.p_args));
  assert(!('actor' in valid.body.p_args));
  for(const bad of [{v:1},{alias:'a'},{alias:'abc/def'},{alias:'aaaaaaaabbbb'},
    {bio:'a'.repeat(201)},{avatar:'file:///x'},{cover:'https://example.org/me'},
    {avatar:'png:bad'},{avatar:'a6'},{discoverable:1},{favorites:[{url:'https://example.org'}]},
    {favorites:Array(9).fill('A')}])assert.equal(await input({...edit,...bad},'demo'),null);
  const avatar='png:iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScL9WQAAAABJRU5ErkJggg==';
  assert.equal((await input({...edit,avatar},'demo')).body.p_args.avatar,avatar);
});
test('aliases work for lookup and invitations, never as a message identity',async()=>{
  const action={v:2,action:'request',target:'@luna_88',device,token};
  assert.equal((await input(action)).body.p_args.target,action.target);
  assert.equal(await input({...action,action:'send',message:'hi'}),null);
  const direct={...action,clientId:'t'.repeat(32),action:'send',target:'A'.repeat(12)};
  assert.equal((await input({...direct,clientId:undefined,message:'Hola'})).body.p_args.message,'Hola');
  assert.equal(await input({...direct,clientId:'invalid',message:'Hola'}),null);
  for(const message of [' ','\u0000','a'.repeat(1001)])assert.equal(await input({...direct,message}),null);
  assert.deepEqual((await input({...direct,message:' Hola! '})).body.p_args,{target:direct.target,clientId:direct.clientId,message:'Hola!'});
});

import assert from 'node:assert/strict';
import test from 'node:test';
import {input,profileFavorites} from './hub.ts';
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

test('private extension files require a signed-in friend and a bounded v2 envelope',async()=>{
  const target='A'.repeat(12),clientId='b'.repeat(32);
  const message='ERIEXT1:file:'+'a'.repeat(64)+':YQ==';
  const file=Buffer.alloc(524288).toString('base64');
  const send={action:'share_extension',v:2,clientId,message,file,target};
  assert.equal(await input(send),null);
  const pushed=await input({...send,device,token,author:target,headers:{cookie:'x'}});
  assert.equal(pushed.rpc,'eri_chat_extension');
  assert.deepEqual(pushed.body.p_args,{target,clientId,message,file});
  for(const bad of [{v:1},{target:'@abc'},{clientId:null},{message:'txt'},
     {file:'abc!'},{file:Buffer.alloc(524289).toString('base64')},{action:'send'}]){
    assert.equal(await input({...send,...bad},'oauth'),null);
  }
  const read={action:'get_extension',v:2,target,id:37};
  const pulled=await input({...read,file,author:target},'oauth');
  assert.equal(pulled.rpc,'eri_chat_extension');
  assert.deepEqual(pulled.body.p_args,{id:37,target});
  for(const id of [null,'1',0,-5,1.5,2**54]){
    assert.equal(await input({...read,id},'oauth'),null);
  }
});

test('profile favorites retain exact release IDs and a backwards-compatible string list',async()=>{
  const edit={action:'edit',revision:1,v:2,name:'Luna',alias:'luna_88',bio:'',favorites:['A','B'],discoverable:false};
  const patch=await input({...edit,favoriteIds:[123,null]},'demo');
  const stored=patch.body.p_args.favorites;
  assert.deepEqual(stored,[{title:'A',id:123},'B']);
  const expected={favorites:['A','B'],favoriteIds:[123,null]};
  assert.deepEqual(profileFavorites({favorites:stored}),expected);
  assert.deepEqual(profileFavorites({profile:{favorites:stored}}),{profile:expected});
  assert.deepEqual(profileFavorites({favorites:['A','B']}),{favorites:['A','B']});
  assert.deepEqual(profileFavorites({favorites:[{title:'A',id:0,url:'https://untrusted.local'}]}),{favorites:['A']});
  assert.deepEqual(profileFavorites({status:'conflict'}),{status:'conflict'});
  for(const favoriteIds of [[1],[1,2,3],['123',null],[{},2],[1,-1],[0,1],[1.2,2],[100000000,1],null]){
    assert.equal(await input({...edit,favoriteIds},'demo'),null);
  }
  assert.equal(await input({...edit,favorites:['A',' A '],favoriteIds:[1,2]},'demo'),null);
});

test('activity shares only vetted display text and public IDs with v2 credentials',async()=>{
  const session='L'.repeat(32), title='A summer sky';
  const item={kind:'anime',title,id:179,episode:'12.5',season:2};
  const start={v:2,action:'activity_start',item,session};
  const v=await input({...start,owner:'another',expires:500,item:{...item,url:'file:///local',headers:{secret:'x'},artist:'unrelated'}},'demo');
  assert.equal(v.rpc,'eri_activity');
  assert.equal(v.body.p_device,null);
  assert.deepEqual(v.body.p_args,{session,item});
  assert.equal(v.body.p_handle,(await input({action:'list',v:2},'demo')).body.p_handle);
  const music={kind:'music',title:'夏',artist:'夜の駅',id:1842};
  const d=await input({...start,token,device,item:music});
  assert.deepEqual(d.body.p_args,{session,item:music});
  assert.equal(d.body.p_device,(await input({action:'list',v:2,device,token})).body.p_device);
  for(const b of [{...start,v:1},{...start,session:''},{...start,session:undefined}]){
    assert.equal(await input(b,'demo'),null);
  }
  for(const invalid of [null,[],{...item,episode:'a/b'},{...item,episode:'1\n'},{...item,id:1e8},
    {...item,season:0},{...item,title:'file:///tmp/video'},{...item,title:'B'.repeat(121)},
    {...item,title:'https://host/file.mp4'},{...item,title:'C:\\downloads\\private.mp4'},
    {...item,kind:'film'},{...music,id:-1},{...music,artist:'\u202esecret'}]){
    assert.equal(await input({...start,item:invalid},'demo'),null);
  }
  assert.equal(await input(start),null);
  for(const action of ['activity_end','activity_keep']){
    assert.deepEqual((await input({...start,action},'demo')).body.p_args,{session});
  }
  const target='B'.repeat(12);
  assert.deepEqual((await input({...start,action:'activity_read',target},'demo')).body.p_args,{target});
  assert.equal(await input({...start,action:'activity_read',target:'@demo'},'demo'),null);
});

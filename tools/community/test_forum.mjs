import assert from 'node:assert/strict';
import test from 'node:test';
import {input} from './hub.ts';

const base={v:2,action:'publish',topic:'feed',text:' ¡Hola! ',clientId:'X'.repeat(32)};
test('publishing validates the topic, media, version and bound identity',async()=>{
  const request=await input({...base,moderator:true,author:'other',token:'secret'},'alice');
  assert.equal(request.rpc,'eri_forum');
  assert.deepEqual(request.body.p_args,{topic:'feed',text:'¡Hola!',clientId:base.clientId});
  for(const bad of [{v:1},{clientId:'x'},{topic:'p/2147483648'},{topic:'a/1/0'},
    {topic:'a/01'},{topic:'feed',parent:1},{topic:'a/23',parent:0},{image:'c1'},
    {image:'https://invalid.example'},{text:' '},{text:'\u202e'},{text:'a'.repeat(1501)}])
    assert.equal(await input({...base,...bad},'alice'),null);
  assert.equal(await input(base),null);
  const rating={action:'rate',v:2,title:'春',anime:3,stars:4};
  for(const bad of [{stars:6},{stars:-1},{stars:1.1},{anime:0},{title:'https://x'}])
    assert.equal(await input({...rating,...bad},'alice'),null);
  for(const stars of [0,1,5])assert.equal((await input({...rating,stars},'alice')).body.p_args.stars,stars);
});

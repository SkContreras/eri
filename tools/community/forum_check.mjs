// Run only inside the disposable PostgreSQL fixture. Exercise the actual hub
// allow-list, identity derivation and service-role RPC together.
import assert from 'node:assert/strict';
import {input} from './hub.ts';

export async function checkForum(sql){
  const call=async(user,action,args={},status='ok')=>{
    const {rpc,body}=await input({v:2,action,...args},user);
    assert.ok(['eri_community','eri_forum'].includes(rpc));
    const hex=Buffer.from(JSON.stringify(body)).toString('hex');
    const data=JSON.parse(sql(`set role service_role;
      select public.${rpc}(p_handle,p_device,p_action,p_args)
      from jsonb_to_record(convert_from(decode('${hex}','hex'),'UTF8')::jsonb)
        as params(p_handle text,p_device text,p_action text,p_args jsonb)`));
    assert.equal(data.status,status,action);
    return data;
  };
  const a='writer', b='reader', m='moderator', topic='a/42/7';
  assert.equal(sql("select has_function_privilege('anon','public.eri_forum(text,text,text,jsonb)','EXECUTE')"),'f');
  assert.equal(sql("select has_table_privilege('authenticated','eri_social.entries','select')"),'f');
  assert.equal(sql("select has_table_privilege('service_role','eri_social.moderators','insert')"),'f');
  await call(a,'discuss',{topic},'inactive');
  const profiles=[];
  for(const name of [a,b,m])profiles.push(await call(name,'enable',{name,color:2}));
  sql(`insert into eri_social.moderators values('${profiles[2].code}')`);
  await call(undefined,'discuss',{topic,token:'a'.repeat(43),device:'b'.repeat(43)},'revoked');
  const publish=(user,topic,key,parent,status)=>call(user,'publish',
    {topic,clientId:key.repeat(32),text:"It's 🌙",parent},status);
  const {id}=await publish(a,'feed','x');
  assert.equal((await publish(a,'feed','x')).id,id);
  const feed=await call(b,'discuss',{topic:'feed'});
  assert.equal(feed.entries.length,1);
  assert.equal(feed.entries[0].name,a);
  assert.equal(feed.feedVersion,2);
  const key=feed.entries[0].authorKey;
  assert.match(key,/^[a-f0-9-]{36}$/);
  assert.equal(feed.entries[0].isFriend,false);
  const first=async viewer=>(await call(viewer,'discuss',{topic:'feed'})).entries[0];
  await call(b,'request',{target:profiles[0].code});
  assert.equal((await first(b)).isFriend,false);
  await call(a,'accept',{target:profiles[1].code});
  assert.equal((await first(b)).isFriend,true);
  assert.equal((await first(b)).authorKey,key);
  assert.equal((await first(m)).isFriend,false);
  await call(a,'remove',{kind:'friend',target:profiles[1].code});
  assert.equal((await first(b)).isFriend,false);
  assert.ok(!JSON.stringify(feed).includes(profiles[0].code));
  const post='p/'+id;
  await publish(b,post,'z');
  assert.equal((await call(a,'discuss',{topic:post})).post.id,id);
  const root=await publish(a,topic,'1');
  const reply=await publish(b,topic,'2',root.id);
  await publish(a,'a/42','3',root.id,'missing');
  await publish(a,'a/42/8','4',root.id,'missing');
  await publish(b,'p/'+root.id,'5',undefined,'missing');
  assert.equal((await call(a,'discuss',{topic,parent:root.id})).entries[0].id,reply.id);
  await call(b,'withdraw',{id},'denied');
  await call(b,'report',{id});
  await call(b,'reports',{},'denied');
  await call(b,'resolve',{id},'denied');
  await call(b,'discuss',{topic:post},'missing');
  assert.equal((await call(m,'reports')).entries[0].id,id);
  await call(m,'resolve',{id});
  await call(b,'discuss',{topic:post});
  await call(m,'withdraw',{id});
  await call(a,'discuss',{topic:post},'missing');
  for(const [user,stars] of [[a,2],[a,5],[b,3]])await call(user,'rate',{anime:42,title:'春',stars});
  assert.deepEqual((await call(b,'discuss',{topic:'a/42'})).rating,{mine:3,average:4,votes:2});
  const board=await call(b,'rankings');
  assert.equal(board.trending[0].recent,2);
  assert.equal(board.recommended[0].anime,42);
  await call(b,'rate',{anime:42,title:'春',stars:0});
  await call(a,'delete_card');
  assert.deepEqual((await call(b,'rankings')).trending,[]);
  const thread=await call(b,'discuss',{topic,parent:root.id});
  assert.equal(thread.parent.name,null);
  assert.equal(thread.entries[0].id,reply.id);
  await call(b,'withdraw',{id:reply.id});
  for(const user of [b,m])await call(user,'delete_card');
  console.log('ERI_FORUM identity, retries, reports, threads, ratings and cleanup passed');
}

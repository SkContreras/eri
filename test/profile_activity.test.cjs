// Run with @electric-sql/pglite in NODE_PATH. No project credentials needed.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const {PGlite} = require('@electric-sql/pglite');
const db = new PGlite();
const sql = text => db.exec(text);
const row = async (text,params) => (await db.query(text,params)).rows[0];
const alice='a'.repeat(64), bob='b'.repeat(64), guest='c'.repeat(64);
const target='A'.repeat(12), friend='B'.repeat(12), outsider='C'.repeat(12);
const phone='d'.repeat(64), session='f'.repeat(32), next='n'.repeat(32);
const anime={kind:'anime',title:'Entre nubes',episode:'8',season:2,id:11};
const music={kind:'music',title:'La estación',artist:'Luna',id:27};
async function rpc(owner,op,args,device=null){
  await sql('set role service_role');
  try {
    return (await row('select public.eri_activity($1,$2,$3,$4) as result',
      [owner,device,'activity_'+op,JSON.stringify(args)])).result;
  } finally {await sql('reset role');}
}
const read=(viewer=bob,peer=target)=>rpc(viewer,'read',{target:peer});
const start=(item=anime,key=session,device=null)=>rpc(alice,'start',{session:key,item},device);
const empty={status:'ok'};
async function run(){
  await sql('create role anon;create role authenticated;create role service_role bypassrls;'+
    'create schema eri_profiles;grant usage on schema eri_profiles to service_role;'+
    'create table eri_profiles.vaults(handle text primary key);create schema cron;'+
    'create table cron.jobs(cmd text);create function cron.schedule(text,text,text) returns void language sql as $$insert into cron.jobs values ($3)$$;');
  const file = name=>fs.readFileSync(name,'utf8');
  await sql(file('tools/community/devices.sql').split('create function public.eri_devices')[0]);
  await sql(file('tools/community/social.sql').split('create function public.eri_social_action')[0]);
  await sql(file('supabase/migrations/20261228213903_profile_activity.sql'));
  await row('insert into eri_profiles.vaults values ($1)',[alice]);
  await row("insert into eri_profiles.devices(vault,proof,label) values ($1,$2,'phone')",[alice,phone]);
  for(const [actor,code] of [[alice,target],[bob,friend],[guest,outsider]]){
    await row("insert into eri_social.cards(actor,code,nickname,color,visible,last_seen) values ($1,$2,'name',1,false,now())",[actor,code]);
  }
  await row('insert into eri_social.links values ($1,$2,true),($2,$3,false)',[friend,target,outsider]);
  for(const role of ['anon','authenticated']){
    await sql('set role '+role);
    await assert.rejects(row('select * from eri_social.now_playing'),/permission denied/);
    await assert.rejects(row("select public.eri_activity('x',null,'activity_read','{}')"),/permission denied/);
    await sql('reset role');
  }
  assert.equal((await start()).active,false);
  await sql('update eri_social.cards set visible=true');
  for(const invalid of [{...anime,url:'file:///private'},{...anime,episode:'path'},{...anime,season:0},
    {...music,artist:9},{...music,episode:'1'},{...music,id:9999999999}]){
    assert.equal((await start(invalid)).status,'invalid');
  }
  assert.equal((await start()).active,true);
  const shown=await read();
  assert.deepEqual(shown.item,anime);
  assert.deepEqual(Object.keys(shown).sort(),['item','status','ttl']);
  assert.ok(shown.ttl>0&&shown.ttl<=60);
  assert.deepEqual(await read(guest),empty);
  assert.deepEqual(await read(bob,outsider),empty);
  assert.deepEqual(await read(bob,'D'.repeat(12)),empty);
  await row('delete from eri_social.links where sender=$1',[friend]);
  assert.deepEqual(await read(),empty);
  await row('insert into eri_social.links values ($1,$2,true)',[target,friend]);
  assert.deepEqual((await read()).item,anime);
  assert.equal((await start(music,next,phone)).active,true);
  await rpc(alice,'end',{session});
  assert.deepEqual(await rpc(alice,'keep',{session}),{status:'ok',active:false,superseded:true});
  assert.deepEqual((await read()).item,music);
  assert.equal((await rpc(alice,'keep',{session:next},phone)).active,true);
  await sql('delete from eri_profiles.devices');
  assert.equal((await start(music,next,phone)).status,'revoked');
  assert.deepEqual(await read(),empty);
  await start();
  await sql('update eri_social.cards set visible=false;update eri_social.cards set visible=true');
  assert.deepEqual(await read(),empty);
  await start();
  await rpc(alice,'end',{session});
  assert.deepEqual(await read(),empty);
  await start();
  await sql("update eri_social.now_playing set expires=now()-interval '1 second'");
  assert.deepEqual(await read(),empty);
  assert.equal((await rpc(alice,'keep',{session})).active,false);
  await sql((await row('select cmd from cron.jobs')).cmd);
  assert.equal((await row('select count(*)::int n from eri_social.now_playing')).n,0);
  await start();
  await row('delete from eri_social.cards where actor=$1',[alice]);
  assert.equal((await row('select count(*)::int n from eri_social.now_playing')).n,0);
  console.log('OK: grants, privacy, friendships, expiry, cleanup, device revocation and late session events.');
}
run().catch(e=>{console.error(e);process.exitCode=1;}).finally(()=>db.close());

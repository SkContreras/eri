// Run with NODE_PATH pointing at an isolated @electric-sql/pglite installation.
// The fixture has no remote connection and models only the columns used here.
const {PGlite}=require('@electric-sql/pglite');
const fs=require('node:fs');
const assert=require('node:assert/strict');
const db=new PGlite();
const sql=q=>db.exec(q);
const row=async(q,args)=>(await db.query(q,args)).rows[0];
const owner='10000000-0000-4000-8000-000000000001';
const other='10000000-0000-4000-8000-000000000002';
const phone='20000000-0000-4000-8000-000000000001';
const desktop='20000000-0000-4000-8000-000000000002';
const guest='20000000-0000-4000-8000-000000000003';
const act=async(user=owner,sid=phone)=> {
  await db.query("select set_config('test.uid',$1,false),set_config('test.sid',$2,false)",[user,sid]);
};
async function rpc(op,args={}){
  await sql('set role authenticated');
  try { return (await row('select public.eri_medals($1,$2) as reply',[op,JSON.stringify(args)])).reply; }
  finally{ await sql('reset role'); }
}
const read=async()=> (await rpc('read',{offset:0})).book;
const hash=n=>n.toString(16).padStart(64,'0');
const start=(n,pos=0,extra={})=>rpc('start',{episode:hash(n),series:hash(123),duration:100,pos,local:false,...extra});
const tick=async(lease,pos,seconds=30)=>{
  // Move only our in-memory fixture's clock to avoid sleeping in tests.
  if(seconds) await db.query("update eri_account.medal_books set observed=clock_timestamp()-$1::int*interval '1 second' where owner=$2",[seconds,owner]);
  return rpc('tick',{lease,pos});
};
async function run(){
  await sql(`
    create schema auth; create schema eri_account; create schema eri_party; create schema eri_social;
    create role authenticated; create role anon;
    grant usage on schema eri_account to authenticated;
    create table auth.users(id uuid primary key);
    create table auth.sessions(id uuid primary key,user_id uuid,not_after timestamptz);
    create function auth.uid() returns uuid language sql as $$select current_setting('test.uid')::uuid$$;
    create function auth.jwt() returns jsonb language sql as $$select jsonb_build_object('session_id',current_setting('test.sid'))$$;
    create table eri_social.cards(actor text unique, code text primary key);
    create table eri_social.links(sender text,recipient text,accepted boolean);
    create table eri_party.rooms(room_hash text,host_hash text,guests jsonb,ended boolean,expires_at timestamptz,created_at timestamptz);
    insert into auth.users values ('${owner}'),('${other}');
    insert into auth.sessions values ('${phone}','${owner}',null),('${desktop}','${owner}',null),('${guest}','${other}',null);
    insert into eri_social.cards values (encode(sha256(convert_to('oauth:${owner}','UTF8')),'hex'),'000000000001'),
      (encode(sha256(convert_to('oauth:${other}','UTF8')),'hex'),'000000000002');
  `);
  await sql(fs.readFileSync('supabase/migrations/20261228100048_verified_medals.sql','utf8'));
  const catalog=fs.readFileSync('lib/services/achievements/catalog.dart','utf8');
  const rules=Array.from(catalog.matchAll(/(\w+)\(\s*Milestone\.(\w+),\s*(\d+),\s*PrizeKind\.(\w+),/g),
    ([,id,metric,goal,kind])=>({id,metric,goal:Number(goal),kind}));
  assert.equal(rules.length,50);
  const stored=(await db.query('select * from eri_account.medal_rules')).rows;
  for(const rule of rules) assert.deepEqual(stored.find(v=>v.id===rule.id),rule);
  await act();
  await sql('set role anon');
  await assert.rejects(sql("select public.eri_medals('read','{}')"),/permission denied/);
  await sql('set role authenticated');
  for(const name of ['medal_books','medal_views','medal_rules']){
    await assert.rejects(sql('select * from eri_account.'+name),/permission denied/);
    await assert.rejects(sql('delete from eri_account.'+name),/permission denied/);
  }
  await sql('reset role');
  const initial=await read();
  assert.deepEqual(Object.keys(initial.dates),['premiere']);
  assert.equal((await rpc('read',{offset:60,counts:{episodes:9999}})).status,'invalid');
  assert.equal((await rpc('style',{pins:['legend'],sky:'tide',version:0,share:false})).status,'invalid');
  assert.equal((await rpc('style',{pins:['premiere'],sky:'cosmos',version:0,share:false})).status,'invalid');
  assert.equal((await start(1,0,{duration:25})).status,'invalid');
  const a=await start(1);
  assert.ok(a.lease);
  assert.equal((await tick(a.lease,85,0)).status,'invalid');
  const b=await tick(a.lease,40);
  assert.ok(b.lease);
  assert.equal((await tick(a.lease,80)).status,'expired');
  await act(owner,desktop);
  assert.equal((await tick(b.lease,80)).status,'expired');
  assert.equal((await start(1,40,{duration:50})).status,'invalid');
  const r=await start(1,20,{local:true});
  const t=await tick(r.lease,60);
  assert.equal((await read()).dates.pilot,undefined);
  const win=await tick(t.lease,81);
  assert.ok(win.done && win.book.dates.pilot && win.book.dates.airmail);
  assert.equal(win.book.counts.episodes,1);
  assert.equal((await start(1)).done,true);
  await act();
  assert.deepEqual((await read()).dates,win.book.dates);
  const style={pins:['pilot','premiere'],sky:'bloom',version:0,share:true};
  assert.equal((await rpc('style',style)).status,'ok');
  assert.equal((await rpc('style',style)).status,'conflict');
  await act(owner,desktop);
  assert.deepEqual((await read()).pins,style.pins);
  await act(other,guest);
  assert.deepEqual(Object.keys((await read()).dates),['premiere']);
  const friends=()=>rpc('friends',{target:'000000000001'});
  assert.deepEqual((await friends()).pins,[]);
  await sql("insert into eri_social.links values('000000000001','000000000002',true)");
  assert.deepEqual(await friends(),{status:'ok',pins:style.pins});
  await act();
  assert.equal((await rpc('style',{...style,share:false,version:1})).status,'ok');
  await act(other,guest);
  assert.deepEqual((await friends()).pins,[]);
  await act();
  const fake=await start(2,0,{room:hash(22),member:hash(23)});
  assert.equal((await tick(fake.lease,82,50)).book.dates.room,undefined);
  await sql(`insert into eri_party.rooms values('${hash(22)}','${hash(23)}',
    jsonb_build_object('other',extract(epoch from now())::bigint+30),false,now()+interval '1 min',now())`);
  const live=await start(3,0,{room:hash(22),member:hash(23)});
  const room=await tick(live.lease,82,50);
  assert.ok(room.book.dates.room && room.book.dates.trio);
  const expired=await start(4);
  assert.equal((await tick(expired.lease,50,105)).status,'expired');
  await sql(`delete from auth.sessions where id='${phone}'`);
  await assert.rejects(read(),/insufficient_privilege|insufficient privilege|42501/);
  await act(owner,desktop);
  assert.equal((await read()).counts.episodes,3);
  // Accelerate the private aggregation functions only in the fixture. Public
  // callers have no access to the simulated dates, durations or counters.
  await sql(`do $$
    declare b eri_account.medal_books; e eri_account.medal_views; dt timestamp;
    begin
      select * into b from eri_account.medal_books where owner='${owner}';
      for i in 4..1000 loop
        dt:=timestamp '2027-01-01' + ((i-4)/3)*interval '1 day' +
          (array[8,12,15,19])[1+(i%4)]*interval '1 hour';
        insert into eri_account.medal_views
          (owner,episode,series,duration,started,touched,watched,local_secs,shared_secs,done)
        values (b.owner,md5('ep'||i),md5('series'||(i%30)),case when i=4 then 3600 when i=5 then 1440 else 100 end,
          dt::date-8,dt,80,case when i%2=0 then 55 else 0 end,case when i%2=1 then 55 else 0 end,true)
        returning * into e;
        b:=eri_account.medal_finish(b,e,dt);
        if i=23 then
          b.pins:='{premiere,pilot,reel}'; b.skies:='{tide,bloom,ridge}';
        end if;
        b:=eri_account.medal_award(b,dt::date);
        if i<1000 and b.dates ? 'legend' then raise exception 'Early final award'; end if;
      end loop;
      if (select count(*) from jsonb_object_keys(b.dates))<>50 then
        raise exception 'Missing pieces %',(select array_agg(id) from eri_account.medal_rules where not b.dates ? id);
      end if;
    end $$`);
  await checkExperience();
  await sql(`delete from auth.users where id='${owner}'`);
  assert.equal((await row('select count(*)::int as n from eri_account.medal_views')).n,0);
  console.log('OK: permissions, two sessions, clock, replay, overlap, styles, privacy, rooms, revocation, cleanup.');
}

async function checkExperience() {
  // Upgrade a live book. No replays or loss of verified dates required.
  const before = await read();
  await sql(fs.readFileSync('supabase/migrations/20261229003649_profile_experience.sql','utf8'));
  const rules = (await db.query('select id,xp from eri_account.medal_rules')).rows;
  const catalog = fs.readFileSync('lib/services/achievements/catalog.dart','utf8');
  const tiers = {common:50, rare:150, epic:350, legendary:750};
  const tierById = new Map(Array.from(catalog.matchAll(
    /(\w+)\(\s*Milestone\.\w+,\s*\d+,\s*PrizeKind\.\w+,\s*PrizeRarity\.(\w+),/g),
    ([,id,rarity]) => [id, tiers[rarity]]));
  assert.equal(tierById.size,50);
  for (const r of rules) assert.equal(tierById.get(r.id), r.xp, r.id);
  const verify = (book,anime) => {
    const xp = book.experience;
    const achievements = Object.keys(book.dates).reduce((sum,id)=>sum+tierById.get(id),0);
    const episodes = book.counts.episodes || 0;
    const total = episodes*10 + anime*100 + achievements;
    let number=1, nextXp=100, current=total;
    while(current>=nextXp) {current-=nextXp; number++; nextXp+=50;}
    assert.deepEqual(xp,{episodes,anime,achievements,total,number,xp:current,nextXp});
  };
  const base = await read();
  assert.deepEqual(base.dates,before.dates);
  assert.equal(base.shareLevel,false);
  verify(base,0);
  assert.deepEqual((await read()).experience,base.experience);
  for(const role of ['authenticated','anon']) {
    await sql('set role '+role);
    for(const statement of [
      'select * from eri_account.xp_catalog',
      'select eri_account.xp_register_release(1,1)',
      "select eri_account.medal_events('read','{}')",
      "select eri_account.xp_completed('"+owner+"')",
      "select eri_account.xp_snapshot(null::eri_account.medal_books)",
      "update eri_account.medal_rules set xp=750",
      "update eri_account.medal_books set completed_anime=99"
    ]) await assert.rejects(sql(statement),/permission denied/);
    await sql('reset role');
  }
  for (const key of ['xp','total','level','anime','experience','shareLevel']) {
    assert.equal((await rpc('read',{offset:0,[key]:1})).status,'invalid');
  }
  assert.equal((await start(5,0,{anime:1})).status,'invalid');
  const stamp=(id,n)=>require('node:crypto').createHash('sha256')
      .update(JSON.stringify(['release',id,n])).digest('hex');
  const finish=async(id,n)=>{
    const playback=await start(1,0,{episode:stamp(id,n)});
    assert.ok(playback.lease);
    return (await tick(playback.lease,80,50)).book;
  };
  const register=async(id,n)=>(await row(
    'select eri_account.xp_register_release($1,$2) as n',[id,n])).n;
  const anime=61000001;
  assert.equal(await register(anime,2),2);
  assert.equal(await register(anime,1),0);
  await assert.rejects(register(anime+1,0),/invalid_parameter_value|invalid parameter/i);
  // Last episode alone, prologue and episodes from another installment cannot
  // fill the missing first chapter. A backfilled manifest applies on refresh.
  verify(await finish(anime,2),0);
  verify(await finish(anime,0),0);
  verify(await finish(anime+1,1),0);
  const awarded=await finish(anime,1);
  verify(awarded,1);
  assert.equal((await start(1,0,{episode:stamp(anime,1)})).done,true);
  assert.deepEqual((await read()).experience,awarded.experience);
  assert.equal(await register(anime+1,1),1);
  const updated=await read();
  verify(updated,2);
  assert.equal(updated.experience.total,awarded.experience.total+100);
  assert.deepEqual((await read()).experience,updated.experience);

  const style={version:updated.version, sky:updated.sky,pins:updated.pins, share:false};
  const target={target:'000000000001'};
  const friends=async()=>{await act(other,guest);const result=await rpc('friends',target);await act(owner,desktop);return result;};
  assert.deepEqual(await friends(),{status:'ok',pins:[]});
  assert.equal((await rpc('style',{...style,shareLevel:'true'})).status,'invalid');
  assert.equal((await rpc('style',{...style,shareLevel:true,xp:500})).status,'invalid');
  const optIn=await rpc('style',{...style,shareLevel:true});
  assert.equal(optIn.book.shareLevel,true);
  verify(optIn.book,2);
  const publicLevel = {status:'ok',pins:[],level:optIn.book.experience.number};
  assert.deepEqual(await friends(),publicLevel);
  assert.equal((await rpc('style',{...style,shareLevel:false})).status,'conflict');
  assert.deepEqual(await friends(),publicLevel);
  await sql('update eri_social.links set accepted=false');
  assert.deepEqual(await friends(),{status:'ok',pins:[]});
  await sql('update eri_social.links set accepted=true');
  // An older device editing the pins must not change level privacy.
  const pins=await rpc('style',{...style,version:optIn.book.version,share:true});
  assert.deepEqual(await friends(),{...publicLevel,pins:style.pins});
  const hidden=await rpc('style',{...style,version:pins.book.version,share:true,shareLevel:false});
  assert.equal(hidden.book.shareLevel,false);
  assert.deepEqual(await friends(),{status:'ok',pins:style.pins});
  await act(other,guest);
  const stranger=await read();
  verify(stranger,0);
  assert.equal(stranger.experience.total,50);
  await act(owner,phone);
  await assert.rejects(read(),/insufficient_privilege|insufficient privilege|42501/);
  await act(owner,desktop);
  // Test exact level boundaries, including beyond the UI milestones.
  const {rows} = await db.query(`
    select n,delta,eri_account.xp_snapshot(jsonb_populate_record(
      null::eri_account.medal_books,jsonb_build_object('dates','{}'::jsonb,
      'counts',jsonb_build_object('episodes',(25::bigint*(n-1)*(n+2))/10+delta),
      'completed_anime',0))) as xp
    from unnest(array[2,3,4,5,20,100,1000,20000]) n cross join generate_series(-1,1) delta`);
  for (const {n,delta,xp} of rows) {
    assert.equal(xp.number,delta<0?n-1:n);
    assert.equal(xp.xp,delta<0?50*n-10:delta*10);
    assert.equal(xp.nextXp,50*(xp.number+1));
  }
  console.log('OK: XP upgrade, all 50 tiers, thresholds, replay, complete releases, read-only access, separate friend controls.');
}

run().catch(e=>{ console.error(e.message,e.where,e.position,e.detail,e.stack?.slice(0,530));process.exitCode=1; }).finally(()=>db.close());

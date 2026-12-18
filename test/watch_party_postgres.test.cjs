const { test } = require('node:test');
const { strict: assert } = require('node:assert');
const { execFileSync, execFile } = require('node:child_process');
const runAsync = require('node:util').promisify(execFile);
const { existsSync, mkdtempSync, readFileSync, rmSync } = require('node:fs');
const { tmpdir } = require('node:os');
const { join } = require('node:path');

// A disposable local PostgreSQL cluster with no TCP listeners. Never uses
// credentials, a remote database, or the developer's default PostgreSQL server.
test('Watch Party membership, capacity, expiry and service-only API in PostgreSQL', async t => {
  if (process.platform !== 'linux' || process.getuid() === 0) return t.skip('needs non-root Linux');
  let bin;
  try {
    bin = process.env.ERI_TEST_PG_BIN || execFileSync('pg_config', ['--bindir'], {encoding:'utf8',stdio:['ignore','pipe','ignore']}).trim();
  } catch { return t.skip('PostgreSQL not installed'); }
  if (!existsSync(join(bin, 'initdb'))) return t.skip('PostgreSQL server tools not installed');
  const root = mkdtempSync(join(tmpdir(),'eri-db-'));
  const dir = join(root,'data');
  const run = (cmd, args, input) => execFileSync(cmd==='psql'?'psql':join(bin,cmd),args,{
    env: {PATH:process.env.PATH, LANG:'C'}, cwd:root, encoding:'utf8',
    input,timeout:30000,stdio:['pipe','pipe','pipe'],
  });
  const sql = (input) => run('psql',['-X','-v','ON_ERROR_STOP=1','-qAt','-h',root,'-U','eri_test','-d','postgres'],input).trim();
  const schema = readFileSync(join(__dirname,'../tools/watch_party/supabase/schema.sql'),'utf8');
  let started=false;
  try {
    run('initdb',['-D',dir,'-U','eri_test','--no-locale','-E','UTF8','--no-sync']);
    run('pg_ctl',['-D',dir,'-l',join(root,'server.log'),'-o',"-c listen_addresses='' -k "+root,'-w','start']);
    started=true;
    // Only the ports to Supabase's extensions are replaced in this test.
    sql(`
      create role anon;
      create role authenticated;
      create role service_role bypassrls;
      create schema realtime;
      grant usage on schema realtime to service_role;
      create table realtime.messages(extension text);
      create function realtime.topic() returns text language sql as $$select 'test'::text$$;
      create function realtime.send(jsonb,text,text,boolean) returns void language plpgsql as $$begin return; end$$;
    `);
    sql(schema.split('create extension if not exists pg_cron')[0]);
    assert.equal(sql("select has_function_privilege('anon','public.eri_party_exchange(text,text,text,jsonb,integer)','execute')"),'f');
    assert.equal(sql("select has_table_privilege('authenticated','eri_party.rooms','select')"),'f');
    const exchange=(action,id,room=99)=>JSON.parse(sql(
      "set role service_role; select public.eri_party_exchange('"+action+"',lpad('"+room+"',64,'0'),lpad('"+id+"',64,'0'),null,0)"
    ));
    assert.equal(exchange('host',1).n,1);
    for(let i=2;i<=11;i++) assert.equal(exchange('join',i).n,i);
    assert.equal(exchange('join',12).status,'full');
    assert.equal(exchange('join',11).n,11);
    assert.equal(exchange('state',2).status,'denied');
    assert.equal(exchange('sync',12).status,'missing');
    assert.equal(exchange('leave',3).status,'end');
    assert.equal(exchange('join',12).n,11);
    assert.equal(exchange('leave',1).status,'end');
    assert.equal(exchange('sync',2).status,'end');
    assert.equal(exchange('host',1,77).n,1);
    sql("update eri_party.rooms set expires_at=now()-interval '1 minute'");
    assert.equal(exchange('join',2,77).status,'missing');
    const migration = name => readFileSync(join(__dirname,'..',name),'utf8').split('select cron.schedule')[0];
    for (const path of [
      'tools/watch_party/supabase/roster.sql','tools/profiles/schema.sql',
      'tools/community/devices.sql','tools/community/social.sql',
      'supabase/migrations/20261214042124_eri_community_profiles_and_chat.sql','supabase/migrations/20261214042125_eri_shared_navigation.sql',
      'supabase/migrations/20261214090000_community_consistency.sql',
      'supabase/migrations/20261214090100_party_readiness.sql',
      'supabase/migrations/20261215010000_community_forum.sql',
      'supabase/migrations/20261215150000_community_feed.sql',
      'supabase/migrations/20261218055758_chat_extensions.sql',
    ]) sql(migration(path));
    for(const suite of ['test.sql','test_v2.sql','test_extensions.sql']){
      console.log(sql("begin; set local role service_role; "+migration('tools/community/'+suite)+" rollback;"));
    }
    const {checkForum} = await import('../tools/community/forum_check.mjs');
    await checkForum(sql);
    // Hold each transaction briefly after the request so the other session
    // can contend for the same final slot before the first transaction commits.
    sql(`insert into eri_social.cards(actor,code,nickname,color)
          select lpad(i::text,64,'0'),lpad(i::text,12,'0'),'viewer',0 from generate_series(1,102) i;
        insert into eri_social.links(sender,recipient)
          select lpad(i::text,12,'0'),'000000000001' from generate_series(2,100) i;`);
    const request = async actor => {
      const query = "begin; set local role service_role; select public.eri_community("+
        "lpad('"+actor+"',64,'0'),null,'request','{\"target\":\"000000000001\"}')->>'status';"+
        "select pg_sleep(0.35); commit;";
      const result = await runAsync('psql',['-X','-v','ON_ERROR_STOP=1','-qAt','-h',root,
        '-U','eri_test','-d','postgres','-c',query],{timeout:10000,env:{PATH:process.env.PATH,LANG:'C'}});
      return result.stdout.trim();
    };
    const statuses = await Promise.all([request(101),request(102)]);
    assert.deepEqual(statuses.sort(),['capacity','ok']);
    assert.equal(sql("select count(*) from eri_social.links where recipient='000000000001'"),'100');
    console.log('ERI_PARTY_POSTGRES capacity=10 reconnect=ok host_only=ok expiry=ok');
  } catch(error) {
    throw new Error(error.stderr || error.message);
  } finally {
    if (started) run('pg_ctl',['-D',dir,'-m','fast','-w','stop']);
    rmSync(root,{recursive:true,force:true});
  }
});

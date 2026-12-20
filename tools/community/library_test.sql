-- Only run on a disposable database with the migration installed.
begin;
insert into auth.users(id) values('10000000-0000-4000-8000-000000000001'),('10000000-0000-4000-8000-000000000002');
insert into auth.sessions(id,user_id) select gen_random_uuid(),id from auth.users
where id in ('10000000-0000-4000-8000-000000000001','10000000-0000-4000-8000-000000000002');
select set_config('request.jwt.claims',json_build_object('sub',user_id,'session_id',id)::text,true)
from auth.sessions where user_id='10000000-0000-4000-8000-000000000001';
set local role authenticated;
do $$
declare
  r jsonb;
begin
  r:=public.eri_library_state(unlock=>true);
  assert r->>'revision'='0' and length(r->>'seed')=43;
  assert public.eri_library_state(unlock=>true)->>'seed'=r->>'seed';
  assert not public.eri_library_state() ? 'seed';
  r:=public.eri_library_state(0,repeat('A',64),false,'{"columns":8,"palette":"amber","accent":"#ffaabb"}');
  assert r->>'revision'='1' and r->'appearance'->>'columns'='8';
  assert public.eri_library_state(0,repeat('B',64))->>'status'='conflict';
  assert public.eri_library_state()->>'sealed'=repeat('A',64);
  assert not public.eri_library_state(1) ? 'sealed';
  assert public.eri_library_state(1,style=>'{"accent":null}')->'appearance'->'accent'='null';
  begin
    perform public.eri_library_state(style=>'{"downloadPath":"local"}');
    raise exception 'Unexpected setting accepted';
  exception when raise_exception then
    if sqlerrm<>'Invalid appearance' then raise; end if;
  end;
  assert not has_function_privilege('anon','public.eri_library_state(bigint,text,boolean,jsonb)','execute');
  assert not has_table_privilege('authenticated','eri_account.libraries','select');
end $$;
reset role;
select set_config('request.jwt.claims',json_build_object('sub',user_id,'session_id',id)::text,true)
from auth.sessions where user_id='10000000-0000-4000-8000-000000000002';
set local role authenticated;
do $$
declare r jsonb := public.eri_library_state();
begin
  assert not r ? 'sealed' and r->'appearance'='{}' and r->>'revision'='0';
end $$;
reset role;
delete from auth.sessions where user_id='10000000-0000-4000-8000-000000000002';
set local role authenticated;
do $$
begin
  perform public.eri_library_state();
  raise exception 'Revoked session accepted';
exception when insufficient_privilege then null;
end $$;
rollback;

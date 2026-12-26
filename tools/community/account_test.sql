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
  r:=public.eri_account_state(0,'{"Language":"es","Theme":"dark","ListMode":"grid","SameeriHomePreviewSeconds":10,"SameeriHomeRecommendationCount":8,"SameeriHomeFullPreview":false,"SameeriMusicAutoplay":true}','{"anilist":{"key":"abc.def.ghi","id":"42"}}',
    jsonb_build_object('id',repeat('A',43),'platform','Linux','packages',jsonb_build_object('animeav1.com','v0.1.4')));
  assert r->>'status'='ok' and r->'linked'->>'anilist'='42' and not r ? 'credentials';
  assert r->'settings'->>'Theme'='dark' and r->'settings'->>'SameeriHomeRecommendationCount'='8';
  assert r->'devices'->0->'packages'->>'animeav1.com'='v0.1.4';
  assert public.eri_account_state(0,'{"Language":"en"}')->>'status'='conflict';
  assert public.eri_account_state(restore=>true)->'credentials'->'anilist'->>'key'='abc.def.ghi';
  begin
    perform public.eri_account_state(1,'{"downloadPath":"local"}');
    raise exception 'Unexpected setting accepted';
  exception when raise_exception then
    if sqlerrm<>'Invalid setting' then raise; end if;
  end;
  r:=public.eri_account_state(1,links=>'{"anilist":null,"tmdb":{"key":"eri:tmdb"}}');
  assert r->'linked'='{"tmdb":"Eri"}';
  assert public.eri_account_state(restore=>true)->'credentials'='{"tmdb":{"key":"eri:tmdb"}}';
end $$;
reset role;
select set_config('request.jwt.claims',json_build_object('sub',user_id,'session_id',id)::text,true)
from auth.sessions where user_id='10000000-0000-4000-8000-000000000002';
set local role authenticated;
do $$
declare r jsonb := public.eri_account_state(restore=>true);
begin
  assert r->'devices'='[]' and r->'credentials'='{}' and r->'settings'='{}';
  assert not has_function_privilege('anon','public.eri_account_state(bigint,jsonb,jsonb,jsonb,boolean)','execute');
  assert not has_table_privilege('authenticated','eri_account.preferences','select');
end $$;
reset role;
delete from auth.sessions where user_id='10000000-0000-4000-8000-000000000002';
set local role authenticated;
do $$
begin
  perform public.eri_account_state();
  raise exception 'Revoked session accepted';
exception when insufficient_privilege then null;
end $$;
rollback;

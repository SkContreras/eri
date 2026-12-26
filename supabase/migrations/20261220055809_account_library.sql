-- Independent of the legacy pairing vault. Never accept a caller-supplied
-- account, Vault id or key. The seed is released only to a live owner session.
create table eri_account.libraries (
  owner uuid primary key references auth.users(id) on delete cascade,
  secret_id uuid unique,
  revision bigint not null default 0,
  sealed text,
  appearance jsonb not null default '{}'
);
alter table eri_account.libraries enable row level security;
revoke all on eri_account.libraries from public,anon,authenticated;
create trigger cleanup after delete on eri_account.libraries
for each row when (old.secret_id is not null) execute function eri_account.cleanup();

create function eri_account.library(known bigint, payload text, unlock boolean, style jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  entry eri_account.libraries;
  seed text;
  answer jsonb;
begin
  if uid is null or not exists (
    select from auth.sessions s where s.user_id=uid and s.id=(auth.jwt()->>'session_id')::uuid
      and (s.not_after is null or s.not_after>now())
  ) then raise insufficient_privilege; end if;
  if style is null or jsonb_typeof(style)<>'object' or octet_length(style::text)>256
    or style - 'columns' - 'palette' - 'accent' <> '{}'
    or (style ? 'columns' and style->'columns' not in ('4','6','8'))
    or (style ? 'palette' and style->'palette' not in ('"neon"','"neutral"','"amber"','"auto"'))
    or (style ? 'accent' and style->'accent'<>'null' and style->>'accent' !~ '^#[a-fA-F0-9]{6}$')
  then raise exception 'Invalid appearance'; end if;
  if payload is not null and (octet_length(payload) not between 44 and 2097152
      or length(payload)%4<>0 or translate(rtrim(payload,'='),
        'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/','')<>''
      or length(payload)-length(rtrim(payload,'='))>2)
  then raise exception 'Invalid library'; end if;
  insert into eri_account.libraries(owner) values(uid) on conflict do nothing;
  select * into strict entry from eri_account.libraries where owner=uid for update;
  if payload is not null and known is distinct from entry.revision then
    return jsonb_build_object('status','conflict');
  end if;
  if unlock and entry.secret_id is null then
    seed := translate(rtrim(encode(extensions.gen_random_bytes(32),'base64'),'='),'+/','-_');
    update eri_account.libraries set secret_id=vault.create_secret(seed)
      where owner=uid returning * into entry;
  elsif unlock then
    select decrypted_secret into strict seed from vault.decrypted_secrets where id=entry.secret_id;
  end if;
  if payload is not null then
    if entry.secret_id is null then raise exception 'Missing library key'; end if;
    update eri_account.libraries set sealed=payload,revision=revision+1
      where owner=uid returning * into entry;
  end if;
  if style<>'{}' then
    update eri_account.libraries set appearance=appearance || style
      where owner=uid returning * into entry;
  end if;
  answer := jsonb_build_object('status','ok','revision',entry.revision,'appearance',entry.appearance);
  if unlock then answer := answer || jsonb_build_object('seed',seed); end if;
  if payload is null and known is distinct from entry.revision and entry.sealed is not null then
    answer := answer || jsonb_build_object('sealed',entry.sealed);
  end if;
  return answer;
end $$;
create function public.eri_library_state(known bigint default 0, payload text default null,
  unlock boolean default false, style jsonb default '{}')
returns jsonb language sql security invoker set search_path='' as $$
  select eri_account.library(known,payload,unlock,style)
$$;
revoke all on function eri_account.library(bigint,text,boolean,jsonb) from public,anon;
revoke all on function public.eri_library_state(bigint,text,boolean,jsonb) from public,anon;
grant execute on function eri_account.library(bigint,text,boolean,jsonb) to authenticated;
grant execute on function public.eri_library_state(bigint,text,boolean,jsonb) to authenticated;

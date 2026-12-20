-- Account data is independent of social handles, public profiles and ERI-P2.
-- Only this private routine can look up a Vault UUID. Callers never supply one.
create schema eri_account;
revoke all on schema eri_account from public, anon, authenticated;
grant usage on schema eri_account to authenticated;

create table eri_account.preferences (
  owner uuid primary key references auth.users(id) on delete cascade,
  revision bigint not null default 0,
  settings jsonb not null default '{}',
  linked jsonb not null default '{}',
  secret_id uuid unique
);
create table eri_account.installations (
  owner uuid references eri_account.preferences(owner) on delete cascade,
  device text not null,
  platform text not null,
  packages jsonb not null,
  updated timestamptz not null default now(),
  primary key (owner,device)
);
alter table eri_account.preferences enable row level security;
alter table eri_account.installations enable row level security;
revoke all on all tables in schema eri_account from public, anon, authenticated;

create function eri_account.cleanup() returns trigger language plpgsql
security definer set search_path='' as $$
begin
  delete from vault.secrets where id=old.secret_id;
  return old;
end $$;
revoke all on function eri_account.cleanup() from public,anon,authenticated;
create trigger cleanup after delete on eri_account.preferences
for each row when (old.secret_id is not null) execute function eri_account.cleanup();

create function eri_account.exchange(
  expected bigint, prefs jsonb, links jsonb, inventory jsonb, restore boolean
) returns jsonb language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  row_data eri_account.preferences;
  k text;
  v jsonb;
  credentials jsonb := '{}';
  devices jsonb;
  device_id text := inventory->>'id';
  packages jsonb := inventory->'packages';
  changed boolean := prefs <> '{}' or links <> '{}';
begin
  -- Check revocation as well as the JWT before touching any credentials.
  if uid is null or not exists (
    select 1 from auth.sessions s where s.user_id=uid and s.id=(auth.jwt()->>'session_id')::uuid
    and (s.not_after is null or s.not_after>now())
  ) then raise insufficient_privilege; end if;
  if jsonb_typeof(prefs) is distinct from 'object' or jsonb_typeof(links) is distinct from 'object'
    or octet_length(prefs::text)>4096 or octet_length(links::text)>16384 then
    raise exception 'Invalid account patch';
  end if;
  for k,v in select * from jsonb_each(prefs) loop
    if not (case
      when k in ('AutoTracking','video.aniSkip.enabled','video.aniSkip.autoIntro',
        'video.aniSkip.autoNext','SameeriHomeRotation','SameeriHomeAnimations',
        'SameeriAnimeThemesEnabled','detailAutoplay','SameeriHomeAutoplay','detailHideSpoilers')
        then jsonb_typeof(v)='boolean'
      when k='Language' then v <@ '["es","en","be","fr","hu","hi","id","ja","pl","ru","ryu","uk","zh","zhHant"]' and jsonb_typeof(v)='string'
      when k='ReadingMode' then v <@ '["standard","rightToLeft","webTonn"]' and jsonb_typeof(v)='string'
      when k='SameeriHomeRotationSeconds' then v::text in ('8','12','20')
      else false end) then raise exception 'Invalid setting'; end if;
  end loop;
  insert into eri_account.preferences(owner) values(uid) on conflict do nothing;
  select * into strict row_data from eri_account.preferences where owner=uid for update;
  if changed and expected is distinct from row_data.revision then
    return jsonb_build_object('status','conflict');
  end if;
  if (links <> '{}' or restore) and row_data.secret_id is not null then
    select decrypted_secret::jsonb into strict credentials from vault.decrypted_secrets
      where id=row_data.secret_id;
  end if;
  for k,v in select * from jsonb_each(links) loop
    if k not in ('anilist','tmdb','animethemes') then raise exception 'Invalid service'; end if;
    if v='null' then
      credentials := credentials - k;
      row_data.linked := row_data.linked - k;
    else
      if jsonb_typeof(v) <> 'object' or jsonb_typeof(v->'key') is distinct from 'string'
        or (v - 'key' - 'id') <> '{}' or length(v->>'key') not between 1 and 8192
        or (k <> 'tmdb' and (coalesce(v->>'id','') !~ '^[1-9][0-9]{0,14}$' or jsonb_typeof(v->'id') <> 'string'))
        or (k='tmdb' and v ? 'id')
        or (k='animethemes' and (v->>'key') !~ '^[0-9A-Za-z%_+=/-]{1,1024}$')
        or (k='tmdb' and (v->>'key') !~ '^(eri:tmdb|[0-9a-fA-F]{32}|[a-zA-Z0-9_-]+[.][a-zA-Z0-9_-]+[.][a-zA-Z0-9_-]+)$')
        or (k='anilist' and (v->>'key') !~ '^[a-zA-Z0-9_-]+[.][a-zA-Z0-9_-]+[.][a-zA-Z0-9_-]+$')
      then raise exception 'Invalid service access'; end if;
      credentials := credentials || jsonb_build_object(k,v);
      row_data.linked := row_data.linked || jsonb_build_object(k,
        case when k <> 'tmdb' then v->>'id' when v->>'key'='eri:tmdb' then 'Eri' else 'Personal' end);
    end if;
  end loop;
  if links <> '{}' then
    if credentials='{}' then
      delete from vault.secrets where id=row_data.secret_id;
      row_data.secret_id := null;
    elsif row_data.secret_id is null then
      row_data.secret_id := vault.create_secret(credentials::text);
    else
      perform vault.update_secret(row_data.secret_id,credentials::text);
    end if;
  end if;
  if changed then
    update eri_account.preferences set settings=settings || prefs, revision=revision+1,
      linked=row_data.linked,secret_id=row_data.secret_id where owner=uid returning * into row_data;
  end if;
  if inventory is not null then
    if coalesce(device_id,'') !~ '^[a-zA-Z0-9_-]{43}$' then raise exception 'Invalid device'; end if;
    if inventory->'forget'='true' then
      delete from eri_account.installations where owner=uid and device=device_id;
    else
      if coalesce(inventory->>'platform','') not in ('Linux','Windows','Android','macOS','iOS','Eri')
        or jsonb_typeof(packages) is distinct from 'object' or octet_length(packages::text)>8192
        or exists(select from jsonb_each(packages) where key !~ '^[a-zA-Z0-9][a-zA-Z0-9._-]{0,99}$'
          or jsonb_typeof(value) <> 'string' or (value#>>'{}') !~ '^[a-zA-Z0-9._+-]{1,32}$')
        then raise exception 'Invalid inventory'; end if;
      insert into eri_account.installations(owner,device,platform,packages)
        values(uid,device_id,inventory->>'platform',packages)
        on conflict(owner,device) do update set packages=excluded.packages,updated=now(),platform=excluded.platform;
      delete from eri_account.installations where owner=uid and device in
        (select device from eri_account.installations where owner=uid order by updated desc offset 12);
    end if;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',device,'platform',platform,'packages',i.packages,
    'updated',updated) order by updated desc),'[]') into devices from eri_account.installations i where owner=uid;
  return jsonb_build_object('status','ok','revision',row_data.revision,'settings',row_data.settings,
    'linked',row_data.linked,'devices',devices) ||
    case when restore then jsonb_build_object('credentials',credentials) else '{}'::jsonb end;
end $$;
revoke all on function eri_account.exchange from public,anon,authenticated;
grant execute on function eri_account.exchange to authenticated;

create function public.eri_account_state(
  expected bigint default null, prefs jsonb default '{}', links jsonb default '{}',
  inventory jsonb default null, restore boolean default false
) returns jsonb language sql security invoker set search_path='' as $$
  select eri_account.exchange(expected,prefs,links,inventory,restore)
$$;
revoke all on function public.eri_account_state from public,anon,authenticated;
grant execute on function public.eri_account_state to authenticated;

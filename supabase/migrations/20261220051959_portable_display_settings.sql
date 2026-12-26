-- Extend only the settings allowlist. Keep existing permissions and session checks.
create or replace function eri_account.exchange(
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
        'SameeriAnimeThemesEnabled','detailAutoplay','SameeriHomeAutoplay','detailHideSpoilers',
        'SameeriMusicAutoplay','SameeriHomeFullPreview')
        then jsonb_typeof(v)='boolean'
      when k='Language' then v <@ '["es","en","be","fr","hu","hi","id","ja","pl","ru","ryu","uk","zh","zhHant"]' and jsonb_typeof(v)='string'
      when k='ReadingMode' then v <@ '["standard","rightToLeft","webTonn"]' and jsonb_typeof(v)='string'
      when k='SameeriHomeRotationSeconds' then v::text in ('8','12','20')
      when k='ListMode' then v in ('"list"', '"grid"')
      when k='Theme' then v in ('"system"', '"light"', '"dark"', '"black"')
      when k='SameeriHomePreviewSeconds' then v::text in ('0','10','15','20','30')
      when k='SameeriHomeRecommendationCount' then v::text in ('3','6','8')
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

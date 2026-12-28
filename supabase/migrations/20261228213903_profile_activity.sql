-- One short-lived playback per social identity. Reuse the same private
-- device ownership and accepted friendships as eri_community. No history.
create unlogged table eri_social.now_playing (
  actor text primary key references eri_social.cards(actor) on delete cascade,
  device text,
  session_key text not null check (session_key ~ '^[a-zA-Z0-9_-]{32}$'),
  item jsonb not null check (jsonb_typeof(item)='object' and octet_length(item::text)<=1200),
  expires timestamptz not null,
  foreign key (actor,device) references eri_profiles.devices(vault,proof) on delete cascade
);
create index now_playing_expiry on eri_social.now_playing(expires);
alter table eri_social.now_playing enable row level security;
revoke all on eri_social.now_playing from public,anon,authenticated;
grant select,insert,update,delete on eri_social.now_playing to service_role;

-- Hiding via a previous app release must also withdraw the live title.
create function eri_social.hide_playback() returns trigger
language plpgsql security invoker set search_path='' as $$
begin
  delete from eri_social.now_playing where actor=new.actor;
  return new;
end;
$$;
revoke all on function eri_social.hide_playback() from public,anon,authenticated;
create trigger clear_hidden_playback after update of visible, last_seen on eri_social.cards
for each row when (not new.visible or new.last_seen is null)
execute function eri_social.hide_playback();

-- The hub verifies the OAuth session or device proof and constructs
-- p_handle. No client-supplied owner, arbitrary URL or clock is accepted.
create function public.eri_activity(p_handle text,p_device text,p_action text,p_args jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
  viewer text;
  online boolean;
  session_id text := p_args->>'session';
  peer text := p_args->>'target';
  item jsonb := p_args->'item';
  live eri_social.now_playing%rowtype;
  ok constant jsonb := '{"status":"ok"}';
  invalid constant jsonb := '{"status":"invalid"}';
begin
  if p_handle is null or length(p_handle)<>64 then return invalid; end if;
  if p_device is not null then
    perform 1 from eri_profiles.devices where vault=p_handle and proof=p_device for share;
    if not found then return '{"status":"revoked"}'; end if;
  end if;
  if p_action='activity_read' then
    if peer is null or peer !~ '^[0-9A-F]{12}$' then return invalid; end if;
    select code into viewer from eri_social.cards where actor=p_handle;
    if not found then return '{"status":"inactive"}'; end if;
    select a.* into live
    from eri_social.cards c
      join eri_social.now_playing a on a.actor=c.actor
    where c.code=peer and c.visible and a.expires>statement_timestamp()
      and exists (
        select from eri_social.links l where l.accepted and
          ((l.sender=viewer and l.recipient=peer) or (l.sender=peer and l.recipient=viewer))
      );
    -- No distinction between a missing profile, a stranger and an idle friend.
    if not found then return ok; end if;
    return ok || jsonb_build_object('item',live.item,
      'ttl',ceil(extract(epoch from live.expires-statement_timestamp()))::int);
  end if;
  if session_id is null or session_id !~ '^[A-Za-z0-9_-]{32}$' then return invalid; end if;
  if p_action='activity_end' then
    delete from eri_social.now_playing where actor=p_handle and session_key=session_id
      and device is not distinct from p_device;
    return ok;
  end if;
  -- Serialize with visibility changes and account removal.
  select visible into online from eri_social.cards where actor=p_handle for share;
  if not found then return '{"status":"inactive"}'; end if;
  if not online then return ok || '{"active":false}'::jsonb; end if;
  if p_action='activity_keep' then
    update eri_social.now_playing set expires=clock_timestamp()+interval '60 seconds'
    where actor=p_handle and session_key=session_id and device is not distinct from p_device
      and expires>clock_timestamp();
    if found then return ok || '{"active":true}'::jsonb; end if;
    return ok || jsonb_build_object('active',false,'superseded',exists(
      select from eri_social.now_playing where actor=p_handle and expires>clock_timestamp()
    ));
  end if;
  if p_action is distinct from 'activity_start' or item is null or jsonb_typeof(item)<>'object'
    or coalesce(item->>'kind','') not in ('anime','music')
    or jsonb_typeof(item->'title') is distinct from 'string'
    or char_length(btrim(item->>'title')) not between 1 and 120
    or item - array['kind','title','id','artist','season','episode'] <> '{}'::jsonb
    or (item ? 'id' and (jsonb_typeof(item->'id')<>'number' or (item->>'id') !~ '^[1-9][0-9]{0,9}$'))
    then return invalid;
  end if;
  if item->>'kind'='anime' then
    if item ? 'artist' or (item ? 'id' and length(item->>'id')>8)
      or (item ? 'season' and (jsonb_typeof(item->'season')<>'number' or (item->>'season') !~ '^[1-9][0-9]{0,2}$'))
      or (item ? 'episode' and (jsonb_typeof(item->'episode')<>'string' or (item->>'episode') !~ '^[0-9]{1,5}([.][0-9]{1,3})?$'))
      then return invalid; end if;
  elsif item ? 'episode' or item ? 'season' or (item ? 'id' and (item->>'id')::bigint>2147483647)
    or (item ? 'artist' and (jsonb_typeof(item->'artist')<>'string' or char_length(btrim(item->>'artist')) not between 1 and 90))
    then return invalid;
  end if;
  insert into eri_social.now_playing(actor,device,session_key,item,expires)
  values(p_handle,p_device,session_id,item,clock_timestamp()+interval '60 seconds')
  on conflict(actor) do update set device=excluded.device,session_key=excluded.session_key,
    item=excluded.item,expires=excluded.expires;
  return ok || '{"active":true}'::jsonb;
end;
$$;
revoke all on function public.eri_activity(text,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.eri_activity(text,text,text,jsonb) to service_role;

-- Reads already exclude expired rows even if cleanup runs late.
select cron.schedule('eri-activity-expiry','* * * * *',
  $$delete from eri_social.now_playing where expires<=now()$$);

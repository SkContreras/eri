-- Eri Watch Party. Apply once in a dedicated Supabase project.
-- Clients can only wake up on broadcast signals. All data lives in this
-- unexposed schema. The Edge Function authenticates each request.
create schema if not exists eri_party;
revoke all on schema eri_party from public, anon, authenticated;
grant usage on schema eri_party to service_role;
create table eri_party.rooms (
  room_hash text primary key check (length(room_hash) = 64),
  host_hash text not null check (length(host_hash) = 64),
  signal text not null default replace(gen_random_uuid()::text, '-', ''),
  guests jsonb not null default '{}'::jsonb,
  frame jsonb,
  sampled_at timestamptz not null default now(),
  expires_at timestamptz not null,
  created_at timestamptz not null default now(),
  ended boolean not null default false
);
alter table eri_party.rooms enable row level security;
revoke all on eri_party.rooms from public, anon, authenticated;
grant select, insert, update, delete on eri_party.rooms to service_role;

-- A subscription can receive a content-free refresh event on an opaque
-- channel. App clients have no policy granting permission to broadcast.
create policy eri_party_receive on realtime.messages
for select to anon, authenticated using (
  extension = 'broadcast' and (select realtime.topic()) ~ '^eri:[0-9a-f]{32}$'
);

create or replace function public.eri_party_exchange(
  p_action text, p_room text, p_member text, p_frame jsonb, p_delay integer
) returns jsonb
language plpgsql security invoker set search_path = ''
as $fn$
declare
  r eri_party.rooms%rowtype;
  stamp timestamptz := clock_timestamp();
  host boolean;
  prior jsonb;
  signal_update boolean := false;
  attendees integer;
begin
  if p_action not in ('host','join','state','sync','leave') or
    p_room !~ '^[0-9a-f]{64}$' or p_member !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('status','invalid');
  end if;

  if p_action = 'host' then
    -- Serialize creation only. Concurrent playback actions lock a single room.
    perform pg_advisory_xact_lock(467563121);
    if not exists (select 1 from eri_party.rooms where room_hash = p_room) then
      -- One host and up to ten guests per room, with headroom for reconnects.
      if (select count(*) from eri_party.rooms where not ended and expires_at > stamp) >= 16 then
        return jsonb_build_object('status','capacity');
      end if;
      insert into eri_party.rooms (room_hash,host_hash,expires_at)
        values (p_room,p_member,stamp + interval '70 seconds');
    end if;
  end if;
  select * into r from eri_party.rooms where room_hash = p_room for update;
  if not found or r.expires_at <= stamp or r.created_at + interval '6 hours' <= stamp then
    return jsonb_build_object('status','missing');
  end if;
  if r.ended then
    return jsonb_build_object('status','end');
  end if;
  host := r.host_hash = p_member;
  if (not host and p_action in ('state','host')) or (host and p_action = 'join') then
    return jsonb_build_object('status','denied');
  end if;

  prior := r.guests;
  select coalesce(jsonb_object_agg(k, v),'{}'::jsonb) into r.guests
    from jsonb_each_text(r.guests) as g(k,v)
    where v::bigint > extract(epoch from stamp);
  if host then
    if p_action = 'leave' then
      r.ended := true;
      r.guests := '{}'::jsonb;
      r.frame := null;
    else
      r.frame := p_frame;
      r.sampled_at := stamp - least(1200, greatest(0, p_delay)) * interval '1 millisecond';
    end if;
    r.expires_at := stamp + interval '70 seconds';
    signal_update := p_action in ('state','leave','host');
  else
    if p_action = 'leave' then
      r.guests := r.guests - p_member;
    else
      if not (r.guests ? p_member) then
        if p_action <> 'join' then
          return jsonb_build_object('status','missing');
        end if;
        if (select count(*) from jsonb_object_keys(r.guests)) >= 10 then
          return jsonb_build_object('status','full');
        end if;
      end if;
      r.guests := r.guests || jsonb_build_object(p_member,
        (extract(epoch from stamp)::bigint + 70)::text);
    end if;
  end if;

  update eri_party.rooms set guests=r.guests, frame=r.frame,
    sampled_at=r.sampled_at, expires_at=r.expires_at, ended=r.ended
    where room_hash=p_room;
  select count(*) into attendees from jsonb_object_keys(r.guests);
  if signal_update or attendees <> (select count(*) from jsonb_object_keys(prior))
    or (p_action = 'join' and not (prior ? p_member)) then
    perform realtime.send('{}'::jsonb, 'refresh', 'eri:' || r.signal, true);
  end if;
  if p_action='leave' then return jsonb_build_object('status','end'); end if;
  return jsonb_build_object('status','ok','topic',r.signal,'n',attendees+1,
    'frame',r.frame,'age',greatest(0, floor(extract(epoch from stamp-r.sampled_at)*1000)::integer));
end;
$fn$;
revoke all on function public.eri_party_exchange(text,text,text,jsonb,integer) from public,anon,authenticated;
grant execute on function public.eri_party_exchange(text,text,text,jsonb,integer) to service_role;

create extension if not exists pg_cron;
select cron.schedule('eri-party-expiry','* * * * *',
  $$delete from eri_party.rooms where expires_at <= now() or created_at < now() - interval '6 hours'$$);

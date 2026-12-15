-- Preserve standalone rooms while requiring navigation support for shared browsing.
alter table eri_party.rooms add column navigation boolean not null default false;
update eri_party.rooms set navigation=true where trip is not null;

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
  navigation boolean:=p_action in ('host2','join2');
begin
  if navigation then p_action:=left(p_action,4); end if;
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
      insert into eri_party.rooms (room_hash,host_hash,signal,expires_at)
        values (p_room, p_member,
          encode(sha256(convert_to(encode(sha256(convert_to(
            'eri-live:' || p_member,'UTF8')),'hex'),'UTF8')),'hex'),
          stamp + interval '70 seconds');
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

  if p_action='host' and navigation and not r.navigation then
    update eri_party.rooms set navigation=true where room_hash=p_room;
  elsif p_action='join' and r.navigation and not navigation then
    return jsonb_build_object('status','missing');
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
  if r.ended then
    perform realtime.send('{}'::jsonb,'end','eri-live:' || r.signal,true);
  elsif not (r.guests ?& array(select jsonb_object_keys(prior)))
     or not (prior ?& array(select jsonb_object_keys(r.guests))) then
    perform realtime.send(jsonb_build_object('n', attendees+1),'members','eri-live:' || r.signal,true);
  elsif signal_update then
    perform realtime.send('{}'::jsonb,'refresh','eri-live:' || r.signal,true);
  end if;
  if p_action='leave' then return jsonb_build_object('status','end'); end if;
  return jsonb_build_object('status','ok','topic',r.signal,'n',attendees+1,
    'frame',r.frame,'age',greatest(0, floor(extract(epoch from stamp-r.sampled_at)*1000)::integer));
end;
$fn$;
revoke all on function public.eri_party_exchange(text,text,text,jsonb,integer) from public,anon,authenticated;
grant execute on function public.eri_party_exchange(text,text,text,jsonb,integer) to service_role;

create or replace function public.eri_party_roster(p_room text,p_member text,p_action text,p_frame jsonb,p_delay integer,p_badge jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
  result jsonb;
  r eri_party.rooms%rowtype;
  names jsonb;
begin
  result:=public.eri_party_exchange(p_action,p_room,p_member,p_frame,p_delay);
  if result->>'status' not in ('ok','end') then return result; end if;
  select * into r from eri_party.rooms where room_hash=p_room for update;
  if not found then return result; end if;
  if r.ended then
    update eri_party.rooms set badges='{}' where room_hash=p_room;
    return result;
  end if;
  select coalesce(jsonb_object_agg(k,v),'{}'::jsonb) into names
    from jsonb_each(r.badges) x(k,v) where k=r.host_hash or r.guests ? k;
  if p_action in ('host','join','host2','join2') and (r.host_hash=p_member or r.guests ? p_member) then
    names:=names-p_member;
    if p_badge is not null then names:=names||jsonb_build_object(p_member,p_badge); end if;
  end if;
  if names<>r.badges then update eri_party.rooms set badges=names where room_hash=p_room; end if;
  if result->>'status' <> 'ok' then return result; end if;
  return result || jsonb_build_object('badges',jsonb_build_array(names->r.host_hash)||
    coalesce((select jsonb_agg(names->k order by k) from jsonb_object_keys(r.guests) x(k)),'[]'::jsonb));
end;
$$;
revoke all on function public.eri_party_roster(text,text,text,jsonb,integer,jsonb) from public,anon,authenticated;
grant execute on function public.eri_party_roster(text,text,text,jsonb,integer,jsonb) to service_role;

create or replace function public.eri_party_flow(
  p_room text,p_member text,p_action text,p_frame jsonb,p_delay integer,
  p_badge jsonb,p_trip jsonb,p_ready text
) returns jsonb language plpgsql security invoker set search_path='' as $$
declare
  result jsonb;
  r eri_party.rooms%rowtype;
  present jsonb;
  host boolean;
  waiting integer:=0;
  moved boolean:=false;
begin
  result:=public.eri_party_roster(p_room,p_member,
    case when p_action in ('host','join') then p_action||'2' else p_action end,p_frame,p_delay,p_badge);
  if result->>'status' not in ('ok','end') then return result; end if;
  select * into r from eri_party.rooms where room_hash=p_room for update;
  if not found then return result; end if;
  if r.ended then
    update eri_party.rooms set trip=null,receipts='{}' where room_hash=p_room;
    return result;
  end if;
  host:=p_member=r.host_hash;
  if host and p_trip is not null and (p_trip->>'id' is distinct from r.trip->>'id') then
    r.trip:=p_trip;
    moved:=true;
    present:='{}';
  else
    select coalesce(jsonb_object_agg(k,v),'{}') into present
      from jsonb_each(r.receipts) x(k,v) where r.guests ? k;
  end if;
  if not host and r.guests ? p_member and p_ready=r.trip->>'id' then
    present:=present||jsonb_build_object(p_member,p_ready);
  elsif not host and p_ready=('!'||(r.trip->>'id')) then
    present:=present-p_member;
  end if;
  if r.trip is not null then
    select count(*) into waiting from jsonb_object_keys(r.guests) x(k) where not (present ? k);
  end if;
  if moved or present<>r.receipts then
    update eri_party.rooms set trip=r.trip,receipts=present where room_hash=p_room;
    perform realtime.send('{}'::jsonb,case when moved then 'trip' else 'seats' end,'eri-live:'||r.signal,true);
  end if;
  if result->>'status'<>'ok' then return result; end if;
  -- Even a delayed playing snapshot must not release guests prematurely.
  if waiting>0 and r.frame->>'a'='true' then
    result:=jsonb_set(result,'{frame,a}','false');
    update eri_party.rooms set frame=result->'frame' where room_hash=p_room;
  end if;
  return result||jsonb_build_object('trip',r.trip,'waiting',waiting);
end; $$;
revoke all on function public.eri_party_flow(text,text,text,jsonb,integer,jsonb,jsonb,text)
  from public,anon,authenticated;
grant execute on function public.eri_party_flow(text,text,text,jsonb,integer,jsonb,jsonb,text)
  to service_role;

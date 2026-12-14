-- One current, encrypted destination and a per-guest readiness receipt.
-- The lease/role checks and private Realtime topics are shared with v1.
alter table eri_party.rooms
  add column trip jsonb,
  add column receipts jsonb not null default '{}'::jsonb;

create function public.eri_party_flow(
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
  result:=public.eri_party_roster(p_room,p_member,p_action,p_frame,p_delay,p_badge);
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

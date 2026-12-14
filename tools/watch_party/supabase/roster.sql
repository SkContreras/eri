-- Upgrade after schema.sql. Legacy clients continue using the original RPC.
alter table eri_party.rooms add column badges jsonb not null default '{}'::jsonb;
create function public.eri_party_roster(p_room text,p_member text,p_action text,p_frame jsonb,p_delay integer,p_badge jsonb)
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
  if p_action in ('host','join') and (r.host_hash=p_member or r.guests ? p_member) then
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

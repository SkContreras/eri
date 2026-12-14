-- Run after tools/profiles/schema.sql. V2 handles have a separate hash domain.
create table eri_profiles.devices (
  vault text not null references eri_profiles.vaults(handle) on delete cascade,
  proof text not null check(length(proof)=64),
  id uuid not null default gen_random_uuid(),
  label text not null check(char_length(label) between 1 and 40),
  seen timestamptz not null default now(),
  primary key(vault,proof), unique(vault,id)
);
create table eri_profiles.pairing (
  vault text primary key references eri_profiles.vaults(handle) on delete cascade,
  ticket text not null check(length(ticket)=64)
);
alter table eri_profiles.devices enable row level security;
alter table eri_profiles.pairing enable row level security;
revoke all on eri_profiles.devices,eri_profiles.pairing from public,anon,authenticated;
grant select,insert,update,delete on eri_profiles.devices,eri_profiles.pairing to service_role;

create function public.eri_devices(p_handle text,p_device text,p_action text,p_args jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
  cmd text:=p_action;
  rev bigint:=coalesce((p_args->>'revision')::bigint,0);
  ticket_hash text:=p_args->>'ticket';
  label_text text:=p_args->>'label';
  ok jsonb:='{"status":"ok"}';
  roster jsonb;
  result jsonb;
begin
  if p_handle is null or p_device is null or p_device !~ '^[0-9a-f]{64}$' or p_handle !~ '^[0-9a-f]{64}$' then
    return jsonb_build_object('status','invalid');
  end if;
  if cmd='create' then
    result:=public.eri_profile_exchange(p_handle,'create',rev,p_args->>'sealed');
    if result->>'status'='ok' then
      insert into eri_profiles.devices(vault,proof,label) values(p_handle,p_device,label_text);
    end if;
    return result;
  end if;
  -- Serialize authorization, revocation and writes on this vault only.
  perform 1 from eri_profiles.vaults where handle=p_handle for update;
  if not found then return jsonb_build_object('status','missing'); end if;
  if not exists(select from eri_profiles.devices where vault=p_handle and proof=p_device) then
    if cmd<>'enroll' then return jsonb_build_object('status','revoked'); end if;
    if (select count(*) from eri_profiles.devices where vault=p_handle)>=12 then
      return jsonb_build_object('status','devices_full');
    end if;
    delete from eri_profiles.pairing where vault=p_handle and ticket=ticket_hash;
    if not found then return jsonb_build_object('status','expired'); end if;
    insert into eri_profiles.devices(vault,proof,label) values(p_handle,p_device,label_text);
  end if;
  update eri_profiles.devices set seen=now() where vault=p_handle and proof=p_device and seen<now()-interval '1 minute';
  if cmd='enroll' then return ok; end if;
  if cmd in ('read','write','erase') then
    return public.eri_profile_exchange(p_handle,cmd,rev,p_args->>'sealed');
  elsif cmd='ticket' then
    insert into eri_profiles.pairing values(p_handle,ticket_hash)
      on conflict(vault) do update set ticket=excluded.ticket;
    return ok;
  elsif cmd='revoke' then
    delete from eri_profiles.devices where vault=p_handle and id=(p_args->>'id')::uuid and proof<>p_device;
    if not found then return jsonb_build_object('status','missing_device'); end if;
    delete from eri_profiles.pairing where vault=p_handle;
  elsif cmd='rename' then
    update eri_profiles.devices set label=label_text where vault=p_handle and proof=p_device;
  elsif cmd='unlink' then
    if (select count(*) from eri_profiles.devices where vault=p_handle)=1 and
      not exists(select from eri_profiles.pairing where vault=p_handle) then
      return jsonb_build_object('status','backup');
    end if;
    delete from eri_profiles.devices where vault=p_handle and proof=p_device;
    return ok;
  elsif cmd<>'devices' then return jsonb_build_object('status','invalid');
  end if;
  select jsonb_agg(jsonb_build_object('id',id,'label',label,'seen',seen,'mine',proof=p_device)
      order by (proof=p_device) desc,seen desc) into roster from eri_profiles.devices where vault=p_handle;
  return ok||jsonb_build_object('devices',roster);
end;
$$;
revoke all on function public.eri_devices(text,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.eri_devices(text,text,text,jsonb) to service_role;

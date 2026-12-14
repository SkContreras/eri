-- Apply once in the Eri project. Only encrypted snapshots enter PostgreSQL.
create schema eri_profiles;
revoke all on schema eri_profiles from public, anon, authenticated;
grant usage on schema eri_profiles to service_role;

create table eri_profiles.vaults (
  handle text primary key check(handle ~ '^[a-f0-9]{64}$'),
  revision bigint not null check(revision > 0),
  sealed text not null check(octet_length(sealed) between 40 and 2097152),
  updated_at timestamptz not null default now()
);
alter table eri_profiles.vaults enable row level security;
revoke all on eri_profiles.vaults from public, anon, authenticated;
grant select,insert,update,delete on eri_profiles.vaults to service_role;

create function public.eri_profile_exchange(
  p_handle text, p_action text, p_revision bigint, p_sealed text
) returns jsonb
language plpgsql security invoker set search_path = ''
as $$
declare
  current_revision bigint;
  snapshot text;
begin
  if p_handle is null or p_handle !~ '^[a-f0-9]{64}$' or
     p_revision is null or p_revision < 0 or p_action is null or
     p_action not in ('create','read','write','erase') then
    return jsonb_build_object('status','invalid');
  end if;
  if p_action in ('create','write') and (p_sealed is null or
      octet_length(p_sealed) not between 40 and 2097152) then
    return jsonb_build_object('status','invalid');
  end if;
  if p_action = 'create' then
    perform pg_advisory_xact_lock(467563122);
    if p_revision <> 0 or exists(select 1 from eri_profiles.vaults where handle=p_handle) then
      return jsonb_build_object('status','conflict');
    end if;
    -- Pilot ceiling on the free project. No eviction of existing libraries.
    if (select count(*) from eri_profiles.vaults) >= 128 then
      return jsonb_build_object('status','capacity');
    end if;
    insert into eri_profiles.vaults(handle,revision,sealed) values(p_handle,1,p_sealed);
    return jsonb_build_object('status','ok','revision',1);
  end if;
  if p_action = 'read' then
    select revision,case when revision<>p_revision then sealed end
      into current_revision,snapshot from eri_profiles.vaults where handle=p_handle;
    if not found then return jsonb_build_object('status','missing'); end if;
    return jsonb_build_object('status','ok','revision',current_revision,'sealed',snapshot);
  end if;
  select revision into current_revision from eri_profiles.vaults where handle=p_handle for update;
  if not found then return jsonb_build_object('status','missing'); end if;
  if current_revision<>p_revision then return jsonb_build_object('status','conflict'); end if;
  if p_action='erase' then
    delete from eri_profiles.vaults where handle=p_handle;
    return jsonb_build_object('status','ok','revision',current_revision);
  end if;
  update eri_profiles.vaults set revision=current_revision+1,sealed=p_sealed,
    updated_at=now() where handle=p_handle;
  return jsonb_build_object('status','ok','revision',current_revision+1);
end;
$$;
revoke all on function public.eri_profile_exchange(text,text,bigint,text) from public,anon,authenticated;
grant execute on function public.eri_profile_exchange(text,text,bigint,text) to service_role;

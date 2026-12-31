-- First consented launches. No client reads, account IDs or raw tokens in events.
create schema eri_metrics;
revoke all on schema eri_metrics from public,anon,authenticated;
grant usage on schema eri_metrics to anon,authenticated;
create table eri_metrics.excluded_accounts (
  owner uuid primary key references auth.users(id) on delete cascade
);
create table eri_metrics.first_installs (
  fingerprint bytea primary key,
  platform text not null,
  version text not null,
  received_on date not null default (now() at time zone 'UTC')::date,
  excluded boolean not null
);
alter table eri_metrics.excluded_accounts enable row level security;
alter table eri_metrics.first_installs enable row level security;
revoke all on eri_metrics.excluded_accounts,eri_metrics.first_installs from public,anon,authenticated;

-- Only this fixed operation crosses RLS. Owner is always taken from the JWT.
create function eri_metrics.record_launch(install_token text,os_name text,app_version text)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  skip_install boolean := false;
begin
  if install_token is null or octet_length(install_token)<>64 or install_token !~ '^[a-f0-9]{64}$'
    or os_name is null or os_name not in ('android','windows','windows-store','linux','ios','macos')
    or app_version is null or octet_length(app_version)>20
    or app_version !~ '^[0-9]{1,6}[.][0-9]{1,6}[.][0-9]{1,6}$'
  then raise exception 'Invalid installation' using errcode='22023'; end if;
  if uid is not null then
    select exists(select 1 from eri_metrics.excluded_accounts where owner=uid) into skip_install;
  end if;
  insert into eri_metrics.first_installs as i(fingerprint,platform,version,excluded)
  values(sha256(convert_to(install_token,'UTF8')),os_name,app_version,skip_install)
  on conflict(fingerprint) do update set excluded=true
  where excluded.excluded and not i.excluded;
  return '{"status":"ok"}'::jsonb;
end $$;
revoke all on function eri_metrics.record_launch(text,text,text) from public,anon,authenticated;
grant execute on function eri_metrics.record_launch(text,text,text) to anon,authenticated;

create function public.eri_first_install(install_token text,os_name text,app_version text)
returns jsonb language sql security invoker set search_path='' as $$
  select eri_metrics.record_launch(install_token,os_name,app_version)
$$;
revoke all on function public.eri_first_install(text,text,text) from public,anon,authenticated;
grant execute on function public.eri_first_install(text,text,text) to anon,authenticated;

create view eri_metrics.daily_installs with (security_invoker=true) as
select received_on,platform,version,count(*) as installations
from eri_metrics.first_installs where not excluded group by 1,2,3;
revoke all on eri_metrics.daily_installs from public,anon,authenticated;

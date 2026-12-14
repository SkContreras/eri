-- Private, opt-in social cards. No public directory, email or playback history.
create schema eri_social;
revoke all on schema eri_social from public,anon,authenticated;
grant usage on schema eri_social to service_role;
create table eri_social.cards (
  actor text primary key check(length(actor)=64),
  code text not null unique default upper(substr(replace(gen_random_uuid()::text,'-',''),1,12)),
  nickname text not null check(char_length(nickname) between 1 and 32),
  color integer not null check(color between 0 and 5),
  visible boolean not null default false,
  last_seen timestamptz,
  changed timestamptz not null default now()
);
create table eri_social.links (
  sender text not null references eri_social.cards(code) on delete cascade,
  recipient text not null references eri_social.cards(code) on delete cascade,
  accepted boolean not null default false,
  check(sender<>recipient),primary key(sender,recipient)
);
create unique index unique_friendship on eri_social.links(least(sender,recipient),greatest(sender,recipient));
create index received_links on eri_social.links(recipient);
create table eri_social.invites (
  sender text not null references eri_social.cards(code) on delete cascade,
  recipient text not null references eri_social.cards(code) on delete cascade,
  room text not null check(length(room)=32),
  expires timestamptz not null, primary key(sender,recipient)
);
create index received_rooms on eri_social.invites(recipient);
alter table eri_social.cards enable row level security;
alter table eri_social.links enable row level security;
alter table eri_social.invites enable row level security;
revoke all on all tables in schema eri_social from public,anon,authenticated;
grant select,insert,update,delete on all tables in schema eri_social to service_role;
-- A card associated with a managed library disappears when that library is erased.
create table eri_social.owners(
  actor text primary key references eri_social.cards(actor) on delete cascade,
  vault text not null unique references eri_profiles.vaults(handle) on delete cascade
);
alter table eri_social.owners enable row level security;
revoke all on eri_social.owners from public,anon,authenticated;
grant select,insert,update,delete on eri_social.owners to service_role;
create function eri_social.remove_card() returns trigger language plpgsql security invoker set search_path='' as $$
begin delete from eri_social.cards where actor=old.actor;return old; end;
$$;
revoke all on function eri_social.remove_card() from public,anon,authenticated;
create trigger remove_vault_card after delete on eri_social.owners for each row execute function eri_social.remove_card();

create function public.eri_social_action(p_handle text,p_device text,p_action text,p_args jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
  me eri_social.cards%rowtype;
  target text:=p_args->>'target';
  cmd text:=p_action;
  friends jsonb;
  ok jsonb:='{"status":"ok"}';
begin
  if p_handle is null or length(p_handle)<>64 then return jsonb_build_object('status','invalid');end if;
  if p_device is not null then
    perform 1 from eri_profiles.devices where vault=p_handle and proof=p_device for share;
    if not found then return jsonb_build_object('status','revoked');end if;
  end if;
  if cmd='enable' then
    insert into eri_social.cards(actor,nickname,color) values(p_handle,p_args->>'name',(p_args->>'color')::int)
      on conflict(actor) do update set nickname=excluded.nickname,color=excluded.color,changed=now();
    if p_device is not null then insert into eri_social.owners values(p_handle,p_handle) on conflict do nothing;end if;
  end if;
  select * into me from eri_social.cards where actor=p_handle for update;
  if not found then return jsonb_build_object('status','inactive'); end if;
  if cmd='delete_card' then
    delete from eri_social.cards where actor=me.actor;
    return ok;
  elsif cmd='visible' then
    me.visible:=(p_args->>'show')::boolean;
    update eri_social.cards set visible=me.visible where actor=me.actor;
  elsif cmd='away' then
    update eri_social.cards set last_seen=null where actor=me.actor;
    return ok;
  elsif cmd in ('request','accept','remove','invite','dismiss') then
    if target is null or target=me.code or not exists(select from eri_social.cards where code=target) then
      return jsonb_build_object('status','unknown');
    end if;
    if cmd='request' then
      if (select count(*) from eri_social.links where sender=me.code or recipient=me.code)>=100 or
         (select count(*) from eri_social.links where sender=target or recipient=target)>=100 then
        return jsonb_build_object('status','capacity');
      end if;
      insert into eri_social.links(sender,recipient) values(me.code,target) on conflict do nothing;
    elsif cmd='accept' then
      update eri_social.links set accepted=true where sender=target and recipient=me.code;
      if not found then return jsonb_build_object('status','unknown');end if;
    elsif cmd='remove' then
      delete from eri_social.links where (sender=target and recipient=me.code) or (sender=me.code and recipient=target);
      delete from eri_social.invites where (sender=target and recipient=me.code) or (sender=me.code and recipient=target);
    elsif cmd='invite' then
      perform 1 from eri_social.links where accepted and
        ((sender=target and recipient=me.code) or (sender=me.code and recipient=target)) for share;
      if not found then return jsonb_build_object('status','not_friends'); end if;
      if not exists(select from eri_party.rooms where room_hash=encode(sha256(convert_to(p_args->>'room','UTF8')),'hex')
          and not ended and expires_at>now()) then return jsonb_build_object('status','ended');end if;
      insert into eri_social.invites values(me.code,target,p_args->>'room',now()+interval '10 minutes')
        on conflict(sender,recipient) do update set expires=excluded.expires,room=excluded.room;
    else
      delete from eri_social.invites where sender=target and recipient=me.code;
    end if;
  elsif cmd not in ('list','enable') then return jsonb_build_object('status','invalid');
  end if;
  if me.visible then
    update eri_social.cards set last_seen=now() where actor=me.actor;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('code',c.code,'name',c.nickname,'color',c.color,
    'kind',case when l.accepted then 'friend' when l.sender=me.code then 'sent' else 'received' end,
    'online',case when l.accepted and c.visible then coalesce(c.last_seen>now()-interval '100 seconds',false) else null end,
    'room',case when l.accepted and r.room_hash is not null then i.room else null end) order by c.nickname),'[]'::jsonb)
  into friends from eri_social.links l join eri_social.cards c on c.code=case when l.sender=me.code then l.recipient else l.sender end
  left join eri_social.invites i on i.sender=c.code and i.recipient=me.code and i.expires>now()
  left join eri_party.rooms r on r.room_hash=encode(sha256(convert_to(i.room,'UTF8')),'hex') and not r.ended and r.expires_at>now()
  where l.sender=me.code or l.recipient=me.code;
  return ok||jsonb_build_object('code',me.code,'visible',me.visible,'contacts',friends,'name',me.nickname,'color',me.color);
end;
$$;
revoke all on function public.eri_social_action(text,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.eri_social_action(text,text,text,jsonb) to service_role;
select cron.schedule('eri-social-expiry','* * * * *',
  $$delete from eri_social.invites i where expires<=now() or not exists(
    select from eri_party.rooms where room_hash=encode(sha256(convert_to(i.room,'UTF8')),'hex') and not ended and expires_at>now())$$);

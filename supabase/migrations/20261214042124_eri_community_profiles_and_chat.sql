-- Upgrade the existing private cards in place. No backfill from Google, the
-- encrypted library, or a person's viewing history. Old clients still use v1.
alter table eri_social.cards
  add column alias text unique check(alias ~ '^[a-z0-9][a-z0-9_]{2,23}$' and alias !~ '^[a-f0-9]{12}$'),
  add column bio text not null default '' check(char_length(bio)<=200),
  add column favorites jsonb not null default '[]' check(jsonb_typeof(favorites)='array' and jsonb_array_length(favorites)<=8),
  add column discoverable boolean not null default false,
  add column avatar text not null default 'a0',
  add column cover text not null default 'c0';

-- Images are never served from a public bucket. Only send their version keys
-- with the roster. Resolve the pixels on demand via an authenticated call.
create table eri_social.pictures (
  owner_code text not null references eri_social.cards(code) on delete cascade,
  slot text not null check(slot in ('avatar','cover')),
  version text not null,
  picture bytea not null check(octet_length(picture) between 32 and 960000),
  primary key(owner_code,slot)
);
alter table eri_social.links add column accepted_at timestamptz;
create function eri_social.mark_accepted() returns trigger language plpgsql security invoker set search_path='' as $$
begin
  if new.accepted and not old.accepted then new.accepted_at:=now(); end if;
  return new;
end; $$;
revoke all on function eri_social.mark_accepted() from public,anon,authenticated;
create trigger accepted_time before update of accepted on eri_social.links
  for each row execute function eri_social.mark_accepted();

-- Keep a short thread per friendship. Removing the relationship (including
-- via an old client) or deleting either card also removes its messages.
create table eri_social.messages (
  sender text not null,
  recipient text not null,
  id bigint generated always as identity primary key,
  author text not null check(author in (sender,recipient)),
  body text not null check(char_length(body) between 1 and 1000),
  sent_at timestamptz not null default now(),
  seen boolean not null default false,
  foreign key(sender,recipient) references eri_social.links(sender,recipient) on delete cascade
);
create index thread_recent on eri_social.messages(sender,recipient,id desc);
create index message_expiry on eri_social.messages(sent_at);
alter table eri_social.pictures enable row level security;
alter table eri_social.messages enable row level security;
revoke all on eri_social.pictures,eri_social.messages from public,anon,authenticated;
grant select,insert,update,delete on eri_social.pictures,eri_social.messages to service_role;
grant usage on sequence eri_social.messages_id_seq to service_role;

-- Whitelist fields explicitly. Never expose actor, vault, device proofs or
-- activity timestamps even when a profile is reached through a mutual friend.
create function eri_social.summary(c eri_social.cards) returns jsonb
language sql immutable security invoker set search_path='' as $$
  select jsonb_build_object('code',c.code,'name',c.nickname,'color',c.color,
    'alias',c.alias,'avatar',c.avatar)
$$;
revoke all on function eri_social.summary(eri_social.cards) from public,anon,authenticated;
grant execute on function eri_social.summary(eri_social.cards) to service_role;

create function public.eri_community(p_handle text,p_device text,p_action text,p_args jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
  me eri_social.cards%rowtype;
  peer eri_social.cards%rowtype;
  link eri_social.links%rowtype;
  target text:=p_args->>'target';
  cmd text:=p_action;
  slot_name text;
  choice text;
  photo bytea;
  result jsonb;
  roster jsonb;
  connections jsonb:='[]';
  ok jsonb:='{"status":"ok"}';
begin
  if p_handle is null or p_handle !~ '^[a-f0-9]{64}$' then return '{"status":"invalid"}'; end if;
  if p_device is not null then
    perform 1 from eri_profiles.devices where vault=p_handle and proof=p_device for share;
    if not found then return '{"status":"revoked"}'; end if;
  end if;

  if cmd='enable' then
    result:=public.eri_social_action(p_handle,p_device,cmd,p_args);
    if result->>'status'<>'ok' then return result; end if;
  end if;
  select * into me from eri_social.cards where actor=p_handle;
  if not found then return '{"status":"inactive"}'; end if;

  if target is not null then
    if left(target,1)='@' then
      select * into peer from eri_social.cards where alias=substr(target,2);
    else
      select * into peer from eri_social.cards where code=target;
    end if;
    if not found then return '{"status":"unknown"}'; end if;
    p_args:=jsonb_set(p_args,'{target}',to_jsonb(peer.code));
  end if;

  if cmd='profile' then
    if peer.code is null then return '{"status":"unknown"}'; end if;
    -- Consent is bilateral. No pending invitations, online status, or friend
    -- codes for people who have not chosen discovery.
    if peer.discoverable or peer.code=me.code then
      select coalesce(jsonb_agg(eri_social.summary(c) order by c.nickname),'[]')
        into connections from eri_social.links l
        join eri_social.cards c on c.code=case when l.sender=peer.code then l.recipient else l.sender end
        where l.accepted and peer.code in (l.sender,l.recipient) and (c.discoverable or peer.code=me.code);
    end if;
    return ok||jsonb_build_object('profile',eri_social.summary(peer)||jsonb_build_object(
      'bio',peer.bio,'cover',peer.cover,'favorites',peer.favorites,
      'discoverable',peer.discoverable,'connections',connections));
  elsif cmd='picture' then
    select picture into photo from eri_social.pictures
      where owner_code=peer.code and version=p_args->>'version' and slot=p_args->>'slot';
    if not found then return '{"status":"unknown"}'; end if;
    return ok||jsonb_build_object('png',replace(encode(photo,'base64'),E'\n',''));
  elsif cmd='edit' then
    perform 1 from eri_social.cards where actor=p_handle for update;
    begin
      update eri_social.cards set alias=p_args->>'alias', bio=p_args->>'bio',
        nickname=p_args->>'name',favorites=p_args->'favorites',
        discoverable=(p_args->>'discoverable')::boolean,changed=now()
        where actor=p_handle;
    exception when unique_violation then return '{"status":"taken"}';
    end;
    foreach slot_name in array array['avatar','cover'] loop
      choice:=p_args->>slot_name;
      if choice is null then continue; end if;
      if choice like 'png:%' then
        photo:=decode(substr(choice,5),'base64');
        choice:=replace(gen_random_uuid()::text,'-','');
        insert into eri_social.pictures values(me.code,slot_name,choice,photo)
          on conflict(owner_code,slot) do update set picture=excluded.picture,version=excluded.version;
      else
        delete from eri_social.pictures where owner_code=me.code and slot=slot_name;
      end if;
      update eri_social.cards set
        avatar=case when slot_name='avatar' then choice else avatar end,
        cover=case when slot_name='cover' then choice else cover end
        where actor=p_handle;
    end loop;
  elsif cmd in ('chat','send') then
    select * into link from eri_social.links where accepted and
      ((sender=me.code and recipient=peer.code) or (recipient=me.code and sender=peer.code)) for update;
    if not found then return '{"status":"not_friends"}'; end if;
    if cmd='send' then
      if (select count(*) from eri_social.messages where sender=link.sender and recipient=link.recipient
          and author=me.code and sent_at>now()-interval '10 seconds')>=12 then return '{"status":"slow"}'; end if;
      insert into eri_social.messages(sender,recipient,author,body)
        values(link.sender,link.recipient,me.code,p_args->>'message');
      delete from eri_social.messages where id in (
        select id from eri_social.messages where sender=link.sender and recipient=link.recipient
        order by id desc offset 100);
    end if;
    update eri_social.messages set seen=true where sender=link.sender and recipient=link.recipient
      and author=peer.code and not seen;
    select coalesce(jsonb_agg(jsonb_build_object('id',id,'mine',author=me.code,'text',body,'at',sent_at)
      order by id),'[]') into result from eri_social.messages
      where sender=link.sender and recipient=link.recipient;
    return ok||jsonb_build_object('messages',result);
  elsif cmd in ('away','delete_card') then
    return public.eri_social_action(p_handle,p_device,cmd,p_args);
  elsif cmd in ('request','accept','remove','invite','dismiss','visible') then
    result:=public.eri_social_action(p_handle,p_device,cmd,p_args);
    if result->>'status'<>'ok' then return result; end if;
  elsif cmd not in ('list','enable') then return '{"status":"invalid"}';
  end if;

  if cmd in ('list','edit') then result:=public.eri_social_action(p_handle,p_device,'list','{}'); end if;
  if result->>'status'<>'ok' then return result; end if;
  select * into me from eri_social.cards where actor=p_handle;
  select coalesce(jsonb_agg(item||jsonb_build_object(
    'alias',c.alias,'avatar',c.avatar,'acceptedAt',case when l.sender=me.code then l.accepted_at end,
    'unread',(select count(*) from eri_social.messages m where m.sender=l.sender and m.recipient=l.recipient
        and m.author=c.code and not m.seen)) order by c.nickname),'[]') into roster
    from jsonb_array_elements(result->'contacts') x(item)
    join eri_social.cards c on c.code=item->>'code'
    join eri_social.links l on (l.sender=me.code and l.recipient=c.code) or (l.recipient=me.code and l.sender=c.code);
  return result||eri_social.summary(me)||jsonb_build_object(
    'contacts',roster,'bio',me.bio,'cover',me.cover,'favorites',me.favorites,'discoverable',me.discoverable);
end; $$;
revoke all on function public.eri_community(text,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.eri_community(text,text,text,jsonb) to service_role;
select cron.schedule('eri-chat-expiry','17 4 * * *',
  $$delete from eri_social.messages where sent_at < now() - interval '30 days'$$);

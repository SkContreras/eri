-- Existing rows start at revision 0. Apply before deploying the updated hub.
alter table eri_social.cards add column edit_revision bigint not null default 0;
alter table eri_social.messages add column client_id text;
create unique index message_attempt on eri_social.messages(author,client_id) where client_id is not null;

create or replace function public.eri_social_action(p_handle text,p_device text,p_action text,p_args jsonb)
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
      on conflict(actor) do nothing;
    if p_device is not null then insert into eri_social.owners values(p_handle,p_handle) on conflict do nothing;end if;
  end if;
  -- Acquire both participant locks in the same order before counting either inbox.
  if cmd='request' then
    perform 1 from eri_social.cards where actor=p_handle or code=target order by code for update;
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
      if exists(select from eri_social.links where sender=target and recipient=me.code) then
        return '{"status":"crossed"}';
      end if;
      if (select count(*) from eri_social.links where sender=me.code or recipient=me.code)>=100 or
         (select count(*) from eri_social.links where sender=target or recipient=target)>=100 then
        return jsonb_build_object('status','capacity');
      end if;
      insert into eri_social.links(sender,recipient) values(me.code,target) on conflict do nothing;
    elsif cmd='accept' then
      update eri_social.links set accepted=true where sender=target and recipient=me.code;
      if not found then return jsonb_build_object('status','unknown');end if;
    elsif cmd='remove' then
      delete from eri_social.links where
        ((sender=target and recipient=me.code) or (sender=me.code and recipient=target))
        and (case when accepted then 'friend' when sender=me.code then 'sent' else 'received' end)=p_args->>'kind';
      if not found then return '{"status":"changed"}'; end if;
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
      delete from eri_social.invites where sender=target and recipient=me.code and room=p_args->>'room';
      if not found then return '{"status":"changed"}'; end if;
    end if;
  elsif cmd not in ('list','enable') then return jsonb_build_object('status','invalid');
  end if;
  if me.visible then
    update eri_social.cards set last_seen=now() where actor=me.actor;
  end if;
  -- The extended caller builds one roster directly from the links below.
  if p_args->>'compact'='true' then return ok; end if;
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

create or replace function public.eri_community(p_handle text,p_device text,p_action text,p_args jsonb)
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
  stamp text;
  connections jsonb:='[]';
  ok jsonb:='{"status":"ok"}';
begin
  if p_handle is null or p_handle !~ '^[a-f0-9]{64}$' then return '{"status":"invalid"}'; end if;
  if p_device is not null then
    perform 1 from eri_profiles.devices where vault=p_handle and proof=p_device for share;
    if not found then return '{"status":"revoked"}'; end if;
  end if;

  p_args:=p_args||'{"compact":true}'::jsonb;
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
    select * into me from eri_social.cards where actor=p_handle for update;
    if not found or me.edit_revision is distinct from (p_args->>'revision')::bigint then
      return '{"status":"conflict"}';
    end if;
    begin
      update eri_social.cards set edit_revision=edit_revision+1,alias=p_args->>'alias', bio=p_args->>'bio',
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
  elsif cmd in ('chat','send','seen') then
    -- Polling is read-only. Only senders serialize against this friendship.
    select * into link from eri_social.links where accepted and
      ((sender=me.code and recipient=peer.code) or (recipient=me.code and sender=peer.code));
    if not found then return '{"status":"not_friends"}'; end if;
    if cmd='seen' then
      update eri_social.messages set seen=true where sender=link.sender and recipient=link.recipient
        and author=peer.code and not seen and id in
          (select value::bigint from jsonb_array_elements_text(p_args->'ids'));
      return ok||jsonb_build_object('unread',(select count(*) from eri_social.messages
        where sender=link.sender and recipient=link.recipient and author=peer.code and not seen));
    elsif cmd='send' then
      perform 1 from eri_social.links where sender=link.sender and recipient=link.recipient and accepted for update;
      if not found then return '{"status":"not_friends"}'; end if;
      if not exists(select from eri_social.messages where author=me.code and client_id=p_args->>'clientId') then
        if (select count(*) from eri_social.messages where sender=link.sender and recipient=link.recipient
          and author=me.code and sent_at>now()-interval '10 seconds')>=12 then return '{"status":"slow"}'; end if;
        insert into eri_social.messages(sender,recipient,author,body,client_id)
          values(link.sender,link.recipient,me.code,p_args->>'message',p_args->>'clientId');
        delete from eri_social.messages where id in (
          select id from eri_social.messages where sender=link.sender and recipient=link.recipient
          order by id desc offset 100);
      end if;
    end if;
    -- Messages are immutable except for seen. Use one snapshot for both the
    -- fingerprint and the payload, including expiry at the start of the thread.
    with messages as materialized (
      select * from eri_social.messages where sender=link.sender and recipient=link.recipient
    ), signature as (
      select concat_ws('-',count(*),min(id),max(id)) as tag from messages
    ) select tag,case when cmd='chat' and tag=p_args->>'stamp' then null else
      (select coalesce(jsonb_agg(jsonb_build_object('id',id,'mine',author=me.code,
        'text',body,'at',sent_at,'clientId',case when author=me.code then client_id end)
        order by id),'[]') from messages) end into stamp,result from signature;
    return ok||jsonb_build_object('stamp',stamp,'messages',result);
  elsif cmd in ('away','delete_card') then
    return public.eri_social_action(p_handle,p_device,cmd,p_args);
  elsif cmd in ('request','accept','remove','invite','dismiss','visible') then
    result:=public.eri_social_action(p_handle,p_device,cmd,p_args);
    if result->>'status'<>'ok' then return result; end if;
  elsif cmd not in ('list','enable') then return '{"status":"invalid"}';
  end if;

  if cmd in ('list','edit') then result:=public.eri_social_action(p_handle,p_device,'list','{"compact":true}'); end if;
  if result->>'status'<>'ok' then return result; end if;
  select * into me from eri_social.cards where actor=p_handle;
  select coalesce(jsonb_agg(eri_social.summary(c)||jsonb_build_object(
    'kind',case when l.accepted then 'friend' when l.sender=me.code then 'sent' else 'received' end,
    'online',case when l.accepted and c.visible then coalesce(c.last_seen>now()-interval '100 seconds',false) end,
    'room',case when l.accepted and r.room_hash is not null then i.room end,
    'acceptedAt',case when l.sender=me.code then l.accepted_at end,
    'unread',(select count(*) from eri_social.messages m where m.sender=l.sender and m.recipient=l.recipient
        and m.author=c.code and not m.seen)) order by c.nickname),'[]') into roster
    from eri_social.links l join eri_social.cards c on c.code=case when l.sender=me.code then l.recipient else l.sender end
    left join eri_social.invites i on i.sender=c.code and i.recipient=me.code and i.expires>now()
    left join eri_party.rooms r on r.room_hash=encode(sha256(convert_to(i.room,'UTF8')),'hex') and not r.ended and r.expires_at>now()
    where l.sender=me.code or l.recipient=me.code;
  return result||eri_social.summary(me)||jsonb_build_object('revision',me.edit_revision,'visible',me.visible,
    'contacts',roster,'bio',me.bio,'cover',me.cover,'favorites',me.favorites,'discoverable',me.discoverable);
end; $$;
revoke all on function public.eri_community(text,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.eri_community(text,text,text,jsonb) to service_role;

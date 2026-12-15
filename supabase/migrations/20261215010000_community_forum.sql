-- After community_consistency and party_readiness. No public PostgREST tables.
-- A topic is the feed, a post (p/ID), or an AniList release (a/ID[/episode]).
create table eri_social.entries (
  id integer generated always as identity primary key,
  author text references eri_social.cards(code) on delete cascade,
  attempt text not null check(attempt ~ '^[A-Za-z0-9_-]{32}$'),
  topic text not null check(topic ~ '^(feed|p/[1-9][0-9]{0,9}|a/[1-9][0-9]{0,7}(/[1-9][0-9]{0,4})?)$'),
  parent integer references eri_social.entries(id) on delete cascade,
  body text not null check(length(btrim(body)) between 1 and 1500),
  picture text check(picture is null or (topic='feed' and length(picture)<=960000)),
  created timestamptz not null default now(),
  unique(author,attempt),
  check(topic<>'feed' or parent is null)
);
create index forum_pages on eri_social.entries(topic,parent,id desc);
create index forum_frequency on eri_social.entries(author,created desc);
create table eri_social.flags (
  entry integer references eri_social.entries(id) on delete cascade,
  reporter text references eri_social.cards(code) on delete cascade,
  created timestamptz not null default now(),
  primary key(entry,reporter)
);
create index forum_reports on eri_social.flags(reporter,created desc);
create table eri_social.moderators (
  member text primary key references eri_social.cards(code) on delete cascade
);
create table eri_social.ratings (
  anime integer not null check(anime between 1 and 99999999),
  voter text references eri_social.cards(code) on delete cascade,
  title text not null check(length(btrim(title)) between 1 and 130),
  stars smallint not null check(stars between 1 and 5),
  changed timestamptz not null default now(),
  primary key(anime,voter)
);
create index forum_votes on eri_social.ratings(voter,changed desc);
alter table eri_social.entries enable row level security;
alter table eri_social.flags enable row level security;
alter table eri_social.moderators enable row level security;
alter table eri_social.ratings enable row level security;
revoke all on eri_social.entries,eri_social.flags,eri_social.moderators,eri_social.ratings from public,anon,authenticated;
grant select,insert,delete on eri_social.entries,eri_social.flags to service_role;
grant select,insert,update,delete on eri_social.ratings to service_role;
grant select on eri_social.moderators to service_role;

-- Preserve other people's contributions as a tombstone when a card is erased.
-- This also handles deletion through a synced vault.
create function eri_social.forget_entries() returns trigger language plpgsql security invoker set search_path='' as $$
begin
  update eri_social.entries set author=null,body='-',picture=null where author=old.code;
  return old;
end;
$$;
revoke all on function eri_social.forget_entries() from public,anon,authenticated;
grant update(author,body,picture) on eri_social.entries to service_role;
create trigger forget_entries before delete on eri_social.cards for each row execute function eri_social.forget_entries();

create function public.eri_forum(p_handle text,p_device text,p_action text,p_args jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
  me text;
  moderator boolean;
  subject text:=p_args->>'topic';
  ref integer:=(p_args->>'id')::integer;
  reply_to integer:=(p_args->>'parent')::integer;
  cursor_id integer:=(p_args->>'before')::integer;
  release_id integer:=(p_args->>'anime')::integer;
  score integer:=(p_args->>'stars')::integer;
  post_id integer;
  result jsonb;
  ok jsonb:='{"status":"ok"}';
begin
  if p_handle is null or p_handle !~ '^[a-f0-9]{64}$' then return '{"status":"invalid"}'; end if;
  if p_device is not null then
    perform 1 from eri_profiles.devices where vault=p_handle and proof=p_device for share;
    if not found then return '{"status":"revoked"}'; end if;
  end if;
  -- Serialize retries and write limits for the same identity.
  select code into me from eri_social.cards where actor=p_handle for update;
  if not found then return '{"status":"inactive"}'; end if;
  moderator:=exists(select from eri_social.moderators where member=me);
  if p_action='rankings' then
    -- One current vote per card. Weight small samples towards three stars.
    with totals as (
      select anime,mode() within group(order by title) as title,count(*) as votes,
        round(avg(stars),2) as average,count(*) filter(where changed>now()-interval '7 days') as recent,
        (sum(stars)+15.0)/(count(*)+5) as weighted
      from eri_social.ratings group by anime
    )
    select jsonb_build_object('trending',coalesce((
      select jsonb_agg(to_jsonb(t)-'weighted' order by recent desc,weighted desc,anime)
      from (select * from totals where recent>0 order by recent desc,weighted desc,anime limit 20)t
    ),'[]'), 'recommended',coalesce((
      select jsonb_agg(to_jsonb(t)-'weighted' order by weighted desc,votes desc,anime)
      from (select * from totals where weighted>3 order by weighted desc,votes desc,anime limit 20)t
    ),'[]')) into result;
    return ok||result;
  elsif p_action='rate' then
    if score=0 then
      delete from eri_social.ratings where anime=release_id and voter=me;
    else
      if (select count(*) from eri_social.ratings where voter=me and changed>now()-interval '1 minute')>=20 then
        return '{"status":"slow"}';
      end if;
      insert into eri_social.ratings(anime,voter,title,stars) values(release_id,me,p_args->>'title',score)
      on conflict(anime,voter) do update set stars=excluded.stars,changed=now()
        where eri_social.ratings.stars<>excluded.stars;
    end if;
    return ok;
  elsif p_action in ('withdraw','report','resolve') then
    perform 1 from eri_social.entries where id=ref and author is not null for update;
    if not found then return '{"status":"missing"}'; end if;
    if p_action='report' then
      if exists(select from eri_social.entries where id=ref and author=me) then return '{"status":"denied"}'; end if;
      insert into eri_social.flags(entry,reporter) values(ref,me) on conflict do nothing;
    elsif p_action='resolve' then
      if not moderator then return '{"status":"denied"}'; end if;
      delete from eri_social.flags where entry=ref;
    else
      update eri_social.entries set author=null,body='-',picture=null where id=ref and (author=me or moderator);
      if not found then return '{"status":"denied"}'; end if;
      delete from eri_social.flags where entry=ref;
    end if;
    return ok;
  elsif p_action='reports' then
    if not moderator then return '{"status":"denied"}'; end if;
  elsif p_action not in ('discuss','publish') or subject is null then
    return '{"status":"invalid"}';
  end if;
  if subject like 'p/%' then
    post_id:=substr(subject,3)::integer;
    select jsonb_build_object('id',e.id,'text',e.body,'image',e.picture,'name',c.nickname,
      'mine',e.author=me,'created',e.created,'topic',e.topic) into result
      from eri_social.entries e join eri_social.cards c on c.code=e.author
      where e.id=post_id and e.topic='feed' and (moderator or not exists(
        select from eri_social.flags f where f.entry=e.id and f.reporter=me)) for share of e;
    if not found then return '{"status":"missing"}'; end if;
    ok:=ok||jsonb_build_object('post',result);
  end if;
  if reply_to is not null then
    if subject='feed' then return '{"status":"invalid"}'; end if;
    select jsonb_build_object('id',e.id,'text',e.body,'name',c.nickname,'mine',e.author=me,
      'created',e.created,'topic',e.topic) into result
      from eri_social.entries e left join eri_social.cards c on c.code=e.author
      where e.id=reply_to and e.topic=subject and (e.author is not null or p_action='discuss')
      and (moderator or not exists(select from eri_social.flags f where f.entry=e.id and f.reporter=me)) for share of e;
    if not found then return '{"status":"missing"}'; end if;
    ok:=ok||jsonb_build_object('parent',result);
  end if;
  if p_action='publish' then
    select id into ref from eri_social.entries where author=me and attempt=p_args->>'clientId';
    if found then return jsonb_build_object('status','ok','id',ref); end if;
    if (select count(*) from eri_social.entries where author=me and created>now()-interval '1 minute')>=10 then
      return '{"status":"slow"}';
    end if;
    insert into eri_social.entries(author,attempt,topic,parent,body,picture)
      values(me,p_args->>'clientId',subject,reply_to,p_args->>'text',p_args->>'image') returning id into ref;
    return jsonb_build_object('status','ok','id',ref);
  end if;
  if subject ~ '^a/[0-9]+$' then
    select jsonb_build_object('votes',count(*),'average',round(avg(stars),2),
      'mine',max(stars) filter(where voter=me)) into result from eri_social.ratings where anime=substr(subject,3)::integer;
    ok:=ok||jsonb_build_object('rating',result);
  end if;
  -- Fetch images only on the post screen, never on a whole page of posts.
  with page as (
    select e.id,e.topic,e.body as text,e.created,c.nickname as name,e.author=me as mine,
      e.picture is not null as media,
      (select count(*) from eri_social.entries r where
        r.topic=case when e.topic='feed' then 'p/'||e.id else e.topic end and
        r.parent is not distinct from case when e.topic='feed' then null::int else e.id end) as replies
    from eri_social.entries e left join eri_social.cards c on c.code=e.author
    where (cursor_id is null or e.id<cursor_id) and
      case when p_action='reports' then e.author is not null and exists(select from eri_social.flags where entry=e.id)
      else e.topic=subject and e.parent is not distinct from reply_to
        and (e.author is not null or (e.topic<>'feed' and exists(select from eri_social.entries where parent=e.id)))
        and (moderator or not exists(select from eri_social.flags where entry=e.id and reporter=me))
      end
    order by e.id desc limit 21
  )
  select jsonb_build_object('more',(select count(*)>20 from page),
    'entries',coalesce(jsonb_agg(to_jsonb(q) order by id desc),'[]')) into result
    from (select * from page order by id desc limit 20)q;
  return ok||result||jsonb_build_object('moderator',moderator);
end;
$$;
revoke all on function public.eri_forum(text,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.eri_forum(text,text,text,jsonb) to service_role;

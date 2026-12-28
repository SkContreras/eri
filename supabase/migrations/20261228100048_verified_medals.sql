-- Account achievements v1. No writable REST tables, no import of client totals.
-- A single rotating playback lease per account serializes devices.
create table eri_account.medal_rules (
  id text primary key,
  metric text not null,
  goal integer not null check (goal > 0),
  kind text not null
);
insert into eri_account.medal_rules(id,metric,goal,kind) values
  ('premiere','days',1,'emblem'),
  ('seed','days',3,'medal'),
  ('lantern','days',7,'emblem'),
  ('orbit','days',30,'medal'),
  ('resident','days',100,'trophy'),
  ('pilot','episodes',1,'medal'),
  ('trio','episodes',3,'emblem'),
  ('reel','episodes',12,'trophy'),
  ('encore','episodes',24,'medal'),
  ('festival','episodes',50,'emblem'),
  ('hundred','episodes',100,'trophy'),
  ('meteor','episodes',365,'medal'),
  ('thousand','episodes',1000,'trophy'),
  ('matinee','morning',1,'medal'),
  ('twilight','sunset',3,'emblem'),
  ('sunday','weekend',5,'medal'),
  ('journey','offline',1,'emblem'),
  ('voyage','offline',10,'trophy'),
  ('room','together',1,'emblem'),
  ('bookmark','returnVisit',1,'medal'),
  ('doubleBill','doubleBill',2,'emblem'),
  ('snack','shorts',3,'medal'),
  ('cinema','feature',1,'medal'),
  ('regular','sameSeries',12,'medal'),
  ('lunch','midday',3,'medal'),
  ('rainbow','weekdays',7,'medal'),
  ('brunch','brunch',3,'medal'),
  ('airmail','hybrid',1,'medal'),
  ('commute','offlineDays',3,'medal'),
  ('duet','together',5,'medal'),
  ('rewind','returnVisit',5,'medal'),
  ('lucky','days',14,'medal'),
  ('leaves','quarters',4,'medal'),
  ('garden','series',5,'emblem'),
  ('river','episodes',7,'emblem'),
  ('helmet','trilogies',3,'emblem'),
  ('shrine','weekendPair',1,'emblem'),
  ('almanac','weeks',4,'emblem'),
  ('soda','dailySeries',3,'emblem'),
  ('postcard','longReturn',1,'emblem'),
  ('triptych','slots',3,'emblem'),
  ('painter','landscapes',3,'emblem'),
  ('festivalPass','formats',3,'emblem'),
  ('lunar','months',12,'trophy'),
  ('sunbird','dayparts',4,'trophy'),
  ('beacon','series',30,'trophy'),
  ('palace','roomDays',10,'trophy'),
  ('harmony','kinds',3,'trophy'),
  ('curator','collection',12,'trophy'),
  ('legend','complete',49,'trophy');

create table eri_account.medal_books (
  owner uuid primary key references auth.users(id) on delete cascade,
  offset_min integer not null check (offset_min between -720 and 840),
  counts jsonb not null default '{}',
  parts jsonb not null default '{}',
  dates jsonb not null default '{}',
  pins text[] not null default array['premiere'],
  sky text not null default 'tide',
  share_code text unique references eri_social.cards(code) on delete set null,
  style_version bigint not null default 0,
  last_visit date,
  last_saturday date,
  watch_day date,
  today_count int not null default 0,
  daily text[] not null default '{}',
  skies text[] not null default array['tide'],
  lease uuid,
  session_id uuid,
  observed timestamptz,
  episode text,
  series text,
  duration integer,
  pos integer,
  downloaded boolean,
  room text,
  member text
);
create table eri_account.medal_views (
  owner uuid not null references eri_account.medal_books(owner) on delete cascade,
  episode text not null,
  series text,
  duration integer not null,
  started date not null,
  touched timestamptz not null,
  spans int4multirange not null default '{}',
  watched integer not null default 0,
  local_secs integer not null default 0,
  shared_secs integer not null default 0,
  done boolean not null default false,
  primary key(owner,episode)
);
create index medal_partial on eri_account.medal_views(owner,touched desc) where not done;
create index medal_series on eri_account.medal_views(owner,series) where done and series is not null;
alter table eri_account.medal_books enable row level security;
alter table eri_account.medal_views enable row level security;
alter table eri_account.medal_rules enable row level security;
revoke all on eri_account.medal_books,eri_account.medal_views,eri_account.medal_rules
  from public,anon,authenticated;

-- The server owns the calendar, progress and award dates. Helpers are private.
create function eri_account.medal_best(c jsonb,k text,v int)
returns jsonb language sql immutable set search_path='' as $$
  select c || jsonb_build_object(k,greatest(coalesce((c->>k)::int,0),v))
$$;
create function eri_account.medal_part(p jsonb,k text,v int,cap int)
returns jsonb language sql immutable set search_path='' as $$
  select case when jsonb_array_length(coalesce(p->k,'[]')) >= cap
    or (p->k) @> to_jsonb(v) then p
    else p || jsonb_build_object(k,coalesce(p->k,'[]') || to_jsonb(v)) end
$$;

create function eri_account.medal_finish(
  b eri_account.medal_books, e eri_account.medal_views, at_time timestamp)
returns eri_account.medal_books language plpgsql set search_path='' as $$
declare
  d date := at_time::date;
  day_id int := to_char(d,'YYYYMMDD')::int;
  wd int := extract(isodow from d);
  h int := extract(hour from at_time);
  k text;
  n int;
  downloaded boolean := e.local_secs*2 >= e.duration;
  shared boolean := e.shared_secs*2 >= e.duration;
begin
  foreach k in array array[
    'episodes',
    case when h>=6 and h<10 then 'morning' end,
    case when h>=18 and h<21 then 'sunset' end,
    case when h>=12 and h<15 then 'midday' end,
    case when wd>=6 then 'weekend' end,
    case when downloaded then 'offline' end,
    case when shared then 'together' end,
    case when d>e.started then 'returnVisit' end,
    case when d-e.started>=7 then 'longReturn' end,
    case when e.duration<600 then 'shorts' end,
    case when e.duration>=3600 then 'feature' end,
    case when least(e.local_secs,e.watched-e.local_secs)*5>=e.duration then 'hybrid' end,
    case when wd=7 and b.last_saturday=d-1 then 'weekendPair' end
  ] loop
    if k is not null then
      b.counts := b.counts || jsonb_build_object(k,coalesce((b.counts->>k)::int,0)+1);
    end if;
  end loop;
  if wd=6 then
    b.last_saturday := d;
    if h<12 then b.parts := eri_account.medal_part(b.parts,'brunch',day_id,3); end if;
  end if;
  if downloaded then b.parts := eri_account.medal_part(b.parts,'offlineDays',day_id,3); end if;
  if shared then b.parts := eri_account.medal_part(b.parts,'roomDays',day_id,10); end if;
  b.parts := eri_account.medal_part(b.parts,'weekdays',wd,7);
  b.parts := eri_account.medal_part(b.parts,'weeks',to_char(d-(wd-1),'YYYYMMDD')::int,4);
  b.parts := eri_account.medal_part(b.parts,'months',extract(month from d)::int,12);
  b.parts := eri_account.medal_part(b.parts,'quarters',extract(quarter from d)::int,4);
  if h>=6 and h<22 then
    b.parts := eri_account.medal_part(b.parts,'dayparts',(h-6)/4+1,4);
  end if;
  b.parts := eri_account.medal_part(b.parts,'formats',
    case when e.duration<600 then 1 when e.duration<3600 then 2 else 3 end,3);
  if b.watch_day is distinct from d then
    b.watch_day:=d; b.today_count:=0; b.daily:='{}';
  end if;
  b.today_count:=b.today_count+1;
  b.counts:=eri_account.medal_best(b.counts,'doubleBill',b.today_count);
  if e.series is not null then
    if cardinality(b.daily)<3 and not e.series=any(b.daily) then
      b.daily:=array_append(b.daily,e.series);
    end if;
    b.counts:=eri_account.medal_best(b.counts,'dailySeries',cardinality(b.daily));
    select count(*) into n from eri_account.medal_views
      where owner=b.owner and done and series=e.series;
    b.counts:=eri_account.medal_best(b.counts,'sameSeries',n);
    if n=1 or n=3 then
      k:=case when n=1 then 'series' else 'trilogies' end;
      b.counts:=b.counts || jsonb_build_object(k,coalesce((b.counts->>k)::int,0)+1);
    end if;
  end if;
  return b;
end $$;

create function eri_account.medal_award(b eri_account.medal_books,d date)
returns eri_account.medal_books language plpgsql set search_path='' as $$
declare
  day_id int := to_char(d,'YYYYMMDD')::int;
  rule record;
  num int;
begin
  if b.last_visit is distinct from d then
    b.last_visit:=d;
    b.counts:=b.counts || jsonb_build_object('days',coalesce((b.counts->>'days')::int,0)+1);
  end if;
  b.counts:=b.counts || (select coalesce(jsonb_object_agg(key,jsonb_array_length(value)),'{}')
                         from jsonb_each(b.parts));
  b.counts:=eri_account.medal_best(b.counts,'slots',cardinality(b.pins));
  b.counts:=eri_account.medal_best(b.counts,'landscapes',cardinality(b.skies));
  select count(distinct kind) into num from eri_account.medal_rules where id=any(b.pins);
  b.counts:=eri_account.medal_best(b.counts,'kinds',num);
  for rule in select * from eri_account.medal_rules
    order by case metric when 'collection' then 1 when 'complete' then 2 else 0 end
  loop
    if rule.metric in ('collection','complete') then
      select count(*) into num from jsonb_object_keys(b.dates) as a(id)
        where id<>'legend' and (rule.metric='complete' or id<>'curator');
      b.counts:=b.counts || jsonb_build_object(rule.metric,num);
    end if;
    if not b.dates ? rule.id and (b.counts->>rule.metric)::int>=rule.goal then
      b.dates:=b.dates || jsonb_build_object(rule.id,day_id);
    end if;
  end loop;
  return b;
end $$;

create function eri_account.medals(op text, args jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare
  uid uuid:=auth.uid();
  sid uuid:=(auth.jwt()->>'session_id')::uuid;
  stamp timestamptz;
  at_time timestamp;
  b eri_account.medal_books;
  e eri_account.medal_views;
  invalid constant jsonb:='{"status":"invalid"}';
  expired constant jsonb:='{"status":"expired"}';
  reply jsonb:='{"status":"ok"}';
  actor_id text;
  client_code text;
  new_pins text[];
  pos_now int;
  delta int;
  elapsed numeric;
  credited int;
  spans_now int4multirange;
  in_room boolean:=false;
  complete boolean:=false;
  offset_value integer;
begin
  if uid is null or sid is null or not exists (
    select 1 from auth.sessions s where s.user_id=uid and s.id=sid
      and (s.not_after is null or s.not_after>clock_timestamp())
  ) then raise insufficient_privilege; end if;
  if op is null or op not in ('read','start','tick','style','friends')
    or jsonb_typeof(args) is distinct from 'object' or octet_length(args::text)>1024
  then return invalid; end if;

  -- Same opaque OAuth handle as the hub. Never take the owner from the caller.
  if op in ('friends','style') then
    actor_id:=encode(sha256(convert_to('oauth:'||uid::text,'UTF8')),'hex');
    select code into client_code from eri_social.cards where actor=actor_id;
  end if;
  if op='friends' then
    if args-'target'<>'{}' or (args->>'target') is null then return invalid; end if;
    select m.pins into new_pins from eri_account.medal_books m
      where m.share_code=args->>'target' and (client_code=m.share_code or exists (
        select 1 from eri_social.links l where l.accepted and
          ((l.sender=client_code and l.recipient=m.share_code)
            or (l.recipient=client_code and l.sender=m.share_code))));
    return reply || jsonb_build_object('pins',coalesce(new_pins,'{}'::text[]));
  end if;
  if op='read' then
    if args-'offset'<>'{}' or coalesce(args->>'offset','') !~ '^-?[0-9]{1,3}$' then return invalid; end if;
    offset_value:=(args->>'offset')::int;
    if offset_value not between -720 and 840 then return invalid; end if;
    insert into eri_account.medal_books(owner,offset_min) values(uid,offset_value)
      on conflict do nothing;
  end if;

  -- The row lock spans checking and rotating the one-use lease and awarding.
  select * into b from eri_account.medal_books where owner=uid for update;
  if not found then return expired; end if;
  stamp:=clock_timestamp();
  at_time:=(stamp at time zone 'UTC')+b.offset_min*interval '1 minute';

  if op='style' then
    if args-array['version','pins','sky','share']<>'{}'
      or jsonb_typeof(args->'pins') is distinct from 'array'
      or jsonb_typeof(args->'share') is distinct from 'boolean'
      or coalesce(args->>'sky','') not in ('tide','bloom','ridge','sunset','cosmos')
    then return invalid; end if;
    if args->'version' is distinct from to_jsonb(b.style_version) then
      return '{"status":"conflict"}';
    end if;
    new_pins:=array(select jsonb_array_elements_text(args->'pins'));
    if cardinality(new_pins)>3
      or cardinality(new_pins)<>(select count(distinct id) from unnest(new_pins) as x(id))
      or not (b.dates ?& new_pins)
      or not (b.dates ? (case args->>'sky' when 'tide' then 'premiere' when 'bloom' then 'pilot'
          when 'ridge' then 'seed' when 'sunset' then 'reel' else 'curator' end))
      or ((args->>'share')::boolean and client_code is null)
    then return invalid; end if;
    b.pins:=new_pins;
    b.sky:=args->>'sky';
    if not b.sky=any(b.skies) then b.skies:=array_append(b.skies,b.sky); end if;
    b.share_code:=case when (args->>'share')::boolean then client_code end;
    b.style_version:=b.style_version+1;
  end if;

  if op in ('start','tick') then
    if coalesce(args->>'pos','') !~ '^[0-9]{1,5}$' then return invalid; end if;
    pos_now:=(args->>'pos')::int;
    if op='start' then
      if args-array['episode','series','duration','pos','local','room','member']<>'{}'
        or coalesce(args->>'episode','') !~ '^[a-f0-9]{64}$'
        or (args ? 'series' and coalesce(args->>'series','') !~ '^[a-f0-9]{64}$')
        or coalesce(args->>'duration','') !~ '^[0-9]{2,5}$'
        or (args->>'duration')::int not between 30 and 21600
        or pos_now>=(args->>'duration')::int
        or jsonb_typeof(args->'local') is distinct from 'boolean'
        or ((args ? 'room' or args ? 'member') and (
          coalesce(args->>'room','') !~ '^[a-f0-9]{64}$' or
          coalesce(args->>'member','') !~ '^[a-f0-9]{64}$' or (args->>'local')::boolean))
      then return invalid; end if;
      select * into e from eri_account.medal_views where owner=uid and episode=args->>'episode';
      if found then
        if e.done then return reply || '{"done":true}'::jsonb; end if;
        if abs(e.duration-(args->>'duration')::int)>2 or pos_now>=e.duration
          or (e.series is not null and args ? 'series' and e.series<>args->>'series')
        then return invalid; end if;
      end if;
      b.episode:=args->>'episode';
      b.series:=coalesce(e.series,args->>'series');
      b.duration:=coalesce(e.duration,(args->>'duration')::int);
      b.downloaded:=(args->>'local')::boolean;
      b.room:=args->>'room';
      b.member:=args->>'member';
    else
      if args-array['lease','pos']<>'{}' or b.lease is null
        or (args->>'lease') is distinct from b.lease::text or b.session_id is distinct from sid
      then return expired; end if;
      elapsed:=extract(epoch from stamp-b.observed);
      if elapsed>100 then return expired; end if;
      delta:=pos_now-b.pos;
      -- No per-request time bonus. Repeated or implausibly fast ticks earn nothing.
      if delta not between 1 and 90 or pos_now>b.duration or delta>2.25*elapsed then return invalid; end if;
      select * into e from eri_account.medal_views where owner=uid and episode=b.episode;
      if not found then
        insert into eri_account.medal_views(owner,episode,series,duration,started,touched)
          values(uid,b.episode,b.series,b.duration,at_time::date,stamp) returning * into e;
        delete from eri_account.medal_views where owner=uid and episode in
          (select episode from eri_account.medal_views where owner=uid and not done
           order by touched desc,episode offset 12);
      end if;
      if e.done then return expired; end if;
      spans_now:=e.spans + int4multirange(int4range(b.pos,pos_now,'[)'));
      select sum(upper(r)-lower(r)) into credited from unnest(spans_now) r;
      delta:=credited-e.watched;
      if b.room is not null and delta>0 then
        -- Require a current host + at least one live guest. Never store a raw invite.
        select exists(select 1 from eri_party.rooms r
          where r.room_hash=b.room and not r.ended and r.expires_at>stamp
          and r.created_at+interval '6 hours'>stamp
          and exists(select 1 from jsonb_each_text(r.guests) g
            where (r.host_hash=b.member or g.key=b.member)
              and g.value::bigint>extract(epoch from stamp))) into in_room;
      end if;
      complete:=credited*5>=4*e.duration;
      update eri_account.medal_views set watched=credited, touched=stamp,
        local_secs=local_secs+case when b.downloaded then delta else 0 end,
        shared_secs=shared_secs+case when in_room then delta else 0 end,
        spans=case when complete then '{}'::int4multirange else spans_now end,
        done=complete,series=coalesce(series,b.series)
        where owner=uid and episode=b.episode returning * into e;
      if complete then
        b:=eri_account.medal_finish(b,e,at_time);
        reply:=reply || '{"done":true}'::jsonb;
      end if;
    end if;
    b.lease:=case when not complete then gen_random_uuid() end;
    update eri_account.medal_books set lease=b.lease,session_id=sid,observed=stamp,
      episode=b.episode,series=b.series,duration=b.duration,pos=pos_now,
      downloaded=b.downloaded,room=case when not complete then b.room end,
      member=case when not complete then b.member end where owner=uid;
    if not complete then
      reply:=reply || jsonb_build_object('lease',b.lease);
      if b.last_visit=at_time::date then return reply; end if;
    end if;
  end if;

  if b.last_visit is distinct from at_time::date or complete or op='style' then
    b:=eri_account.medal_award(b,at_time::date);
    update eri_account.medal_books set
      last_visit=b.last_visit,last_saturday=b.last_saturday,watch_day=b.watch_day,
      today_count=b.today_count,daily=b.daily,counts=b.counts,dates=b.dates,parts=b.parts,
      pins=b.pins,sky=b.sky,skies=b.skies,share_code=b.share_code,style_version=b.style_version
    where owner=uid;
  end if;
  return reply || jsonb_build_object('book',jsonb_build_object(
    'counts',b.counts,'dates',b.dates,'pins',b.pins,'sky',b.sky,'version',b.style_version,
    'share',b.share_code is not null,
    'parts', b.parts-array['weeks','brunch','offlineDays','roomDays']));
end $$;

create function public.eri_medals(op text, args jsonb)
returns jsonb language sql security invoker set search_path='' as $$
  select eri_account.medals(op,args)
$$;
revoke all on function eri_account.medal_best(jsonb,text,int),
  eri_account.medal_part(jsonb,text,int,int),
  eri_account.medal_finish(eri_account.medal_books,eri_account.medal_views,timestamp),
  eri_account.medal_award(eri_account.medal_books,date),
  eri_account.medals(text,jsonb),public.eri_medals(text,jsonb)
  from public,anon,authenticated;
grant execute on function eri_account.medals(text,jsonb),public.eri_medals(text,jsonb) to authenticated;

-- XP is a projection of the existing server ledger. There is no add-XP RPC,
-- editable total, or second playback stream. Include past verified awards.
alter table eri_account.medal_rules add column xp smallint;
update eri_account.medal_rules set xp = case
  when id in ('premiere','seed','pilot','trio','matinee','journey','room','bookmark','doubleBill','snack','cinema','river','triptych') then 50
  when id in ('lantern','reel','encore','twilight','sunday','regular','lunch','airmail','commute','garden','helmet','shrine','soda','postcard','painter','festivalPass','lucky') then 150
  when id in ('orbit','festival','hundred','voyage','rainbow','brunch','duet','rewind','almanac','sunbird','beacon','palace','harmony','curator') then 350
  when id in ('resident','meteor','thousand','leaves','lunar','legend') then 750
end;
alter table eri_account.medal_rules
  alter column xp set not null,
  add constraint medal_xp_tier check (xp in (50,150,350,750));

-- Independent of the opt-in to sharing pins. A deleted card opts out.
alter table eri_account.medal_books
  add column level_code text unique references eri_social.cards(code) on delete set null,
  add column completed_anime integer not null default 0 check (completed_anime >= 0);

-- Admin-only mapping of the existing canonical episode fingerprints. No
-- owners, titles, URLs, provider keys or raw release IDs in this table.
create table eri_account.xp_catalog (
  episode text primary key,
  anime text not null,
  required smallint not null check (required between 1 and 20000)
);
alter table eri_account.xp_catalog enable row level security;
revoke all on eri_account.xp_catalog from public, anon, authenticated;

-- Load trusted FINISHED releases with tools/community/xp_catalog.dart.
-- Only the database operator may change this manifest. Never accept a
-- playlist length, a completion flag or a list of stamps from a client.
create function eri_account.xp_register_release(release_id int, episodes int)
returns int language plpgsql strict security invoker set search_path = '' as $$
declare
  prefix text := '["release",' || release_id || ',';
  first_stamp text := encode(sha256(convert_to(prefix || '1]', 'UTF8')), 'hex');
  added int;
begin
  if release_id <= 0 or episodes not between 1 and 20000 then
    raise invalid_parameter_value;
  end if;
  -- Published sets are immutable. Re-importing an edition cannot shorten it.
  if exists (select 1 from eri_account.xp_catalog where episode = first_stamp)
  then return 0; end if;
  insert into eri_account.xp_catalog(episode, anime, required)
    select encode(sha256(convert_to(prefix || n || ']', 'UTF8')), 'hex'),
           first_stamp, episodes
    from generate_series(1, episodes) as chapters(n);
  get diagnostics added = row_count;
  return added;
end $$;

-- Both sides are unique per episode. Exact coverage of 1..N is mandatory.
-- Only evaluated for a private refresh or a newly completed episode.
create function eri_account.xp_completed(uid uuid)
returns int language sql stable security invoker set search_path = '' as $$
  select count(*)::int from (
    select c.anime
    from eri_account.medal_views v
    join eri_account.xp_catalog c on c.episode = v.episode
    where v.owner = uid and v.done
    group by c.anime
    having count(*) = max(c.required)
  ) finished
$$;

-- Level N starts at 25*(N-1)*(N+2). Use numeric arithmetic at boundaries.
create function eri_account.xp_snapshot(b eri_account.medal_books)
returns jsonb language sql stable security invoker set search_path = '' as $$
  with points as (
    select coalesce((b.counts->>'episodes')::bigint, 0) as episodes,
           b.completed_anime as anime,
           coalesce(sum(r.xp), 0) as achievements
    from eri_account.medal_rules r where b.dates ? r.id
  ), balance as (
    select *, episodes * 10 + anime::bigint * 100 + achievements as total
    from points
  ), progress as (
    select *, floor((sqrt(9 + 0.16 * total) - 1) / 2)::bigint as n
    from balance
  )
  select jsonb_build_object(
    'episodes', episodes, 'anime', anime, 'achievements', achievements,
    'total', total, 'number', n, 'xp', total - 25 * (n-1) * (n+2),
    'nextXp', 50 * (n+1)
  ) from progress
$$;

-- Keep all existing authentication, live session checks, single-use playback
-- leases, time validation, style versions and row locks in one implementation.
alter function eri_account.medals(text,jsonb) rename to medal_events;
revoke all on function eri_account.medal_events(text,jsonb),
  eri_account.xp_register_release(int,int), eri_account.xp_completed(uuid),
  eri_account.xp_snapshot(eri_account.medal_books) from public, anon, authenticated;

create function eri_account.medals(op text, args jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  result jsonb;
  b eri_account.medal_books;
  new_count int;
  my_code text;
  shared_level bigint;
  change_level boolean := op = 'style' and args ? 'shareLevel';
begin
  if uid is null then raise insufficient_privilege; end if;
  if change_level then
    if jsonb_typeof(args->'shareLevel') is distinct from 'boolean' then
      return '{"status":"invalid"}';
    end if;
    if (args->>'shareLevel')::boolean then
      select code into my_code from eri_social.cards
        where actor = encode(sha256(convert_to('oauth:' || uid::text, 'UTF8')), 'hex');
      if my_code is null then return '{"status":"invalid"}'; end if;
    end if;
  end if;

  -- The original RPC checks auth.sessions for every operation, including
  -- friends, and rejects extra fields before mutating any state.
  result := eri_account.medal_events(op, case when change_level
    then args - 'shareLevel' else args end);
  if result->>'status' is distinct from 'ok' then return result; end if;

  if op = 'friends' then
    select (eri_account.xp_snapshot(m)->>'number')::bigint into shared_level
    from eri_account.medal_books m
    join eri_social.cards viewer on viewer.actor =
      encode(sha256(convert_to('oauth:' || uid::text, 'UTF8')), 'hex')
    where m.level_code = args->>'target'
      and (viewer.code = m.level_code or exists (
        select 1 from eri_social.links l where l.accepted and
          ((l.sender = viewer.code and l.recipient = m.level_code)
          or (l.recipient = viewer.code and l.sender = m.level_code))));
    -- Never return totals, dates, private awards or viewing counts to a friend.
    if shared_level is not null then
      result := result || jsonb_build_object('level', shared_level);
    end if;
    return result;
  end if;
  if not result ? 'book' then return result; end if;

  -- The account row remains locked by medal_events until this transaction ends.
  if change_level then
    update eri_account.medal_books set level_code = my_code where owner = uid;
  end if;
  select * into strict b from eri_account.medal_books where owner = uid;
  if op = 'read' or result->'done' = 'true'::jsonb then
    new_count := eri_account.xp_completed(uid);
    if new_count > b.completed_anime then
      b.completed_anime := new_count;
      update eri_account.medal_books set completed_anime = new_count where owner = uid;
    end if;
  end if;
  return jsonb_set(result, '{book}', (result->'book') || jsonb_build_object(
    'shareLevel', b.level_code is not null,
    'experience', eri_account.xp_snapshot(b)));
end $$;

create or replace function public.eri_medals(op text, args jsonb)
returns jsonb language sql security invoker set search_path = '' as $$
  select eri_account.medals(op, args)
$$;
revoke all on function eri_account.medals(text,jsonb), public.eri_medals(text,jsonb)
  from public, anon, authenticated;
grant execute on function eri_account.medals(text,jsonb), public.eri_medals(text,jsonb)
  to authenticated;

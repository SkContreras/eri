-- A script is a private attachment, never part of the polling response.
-- The same 100-message limit, expiry and friendship cascades apply to both.
create table eri_social.extension_files (
  message_id bigint primary key references eri_social.messages(id) on delete cascade,
  content bytea not null check (octet_length(content) between 1 and 524288)
);
alter table eri_social.extension_files enable row level security;
revoke all on eri_social.extension_files from public, anon, authenticated;
grant select, insert on eri_social.extension_files to service_role;

create function public.eri_chat_extension(p_handle text, p_device text, p_action text, p_args jsonb)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
  peer text := p_args->>'target';
  wire text := p_args->>'message';
  attempt text := p_args->>'clientId';
  payload bytea;
  thread jsonb;
  mid bigint;
begin
  if peer is null or peer !~ '^[A-F0-9]{12}$' then return '{"status":"invalid"}'; end if;
  if p_action='share_extension' then
    if wire is null or length(wire)>1000 or wire !~ '^ERIEXT1:file:[0-9a-f]{64}:[A-Za-z0-9_-]+={0,2}$'
       or attempt is null or attempt !~ '^[A-Za-z0-9_-]{32}$'
       or coalesce(length(p_args->>'file'),0) not between 4 and 699052 then
      return '{"status":"invalid"}';
    end if;
    begin
      payload := decode(p_args->>'file','base64');
    exception when data_exception then return '{"status":"invalid"}';
    end;
    if octet_length(payload) not between 1 and 524288 or
       encode(sha256(payload),'hex') <> split_part(wire,':',3) then return '{"status":"invalid"}'; end if;
    -- Reuse the regular authenticated send, including its friendship lock,
    -- per-author retry key and rate limit. Never pass the file into chat.
    thread := public.eri_community(p_handle,p_device,'send',
      jsonb_build_object('target',peer,'clientId',attempt,'message',wire));
    if thread->>'status' <> 'ok' then return thread; end if;
    select (m->>'id')::bigint into mid from jsonb_array_elements(thread->'messages') m
      where m->>'mine'='true' and m->>'clientId'=attempt and m->>'text'=wire;
    if mid is null then return '{"status":"changed"}'; end if;
    insert into eri_social.extension_files(message_id,content) values(mid,payload)
      on conflict(message_id) do nothing;
    return jsonb_build_object('status','ok','id',mid);
  elsif p_action='get_extension' then
    if coalesce(p_args->>'id','') !~ '^[1-9][0-9]{0,15}$' then return '{"status":"invalid"}'; end if;
    thread := public.eri_community(p_handle,p_device,'chat',jsonb_build_object('target',peer));
    if thread->>'status' <> 'ok' then return thread; end if;
    -- Only an incoming, unexpired message in THIS authenticated pair.
    select f.content into payload from jsonb_array_elements(thread->'messages') m
      join eri_social.extension_files f on f.message_id=(m->>'id')::bigint
      where m->>'mine'='false' and m->>'id'=p_args->>'id'
        and (m->>'at')::timestamptz > now()-interval '30 days';
    if not found then return '{"status":"unavailable"}'; end if;
    return jsonb_build_object('status','ok','file',replace(encode(payload,'base64'),E'\n',''));
  end if;
  return '{"status":"invalid"}';
end;
$$;
revoke all on function public.eri_chat_extension(text,text,text,jsonb) from public, anon, authenticated;
grant execute on function public.eri_chat_extension(text,text,text,jsonb) to service_role;

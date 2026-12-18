-- Run with a disposable database or in a rolled-back transaction.
do $test$
declare
  a text := encode(sha256(convert_to(gen_random_uuid()::text,'UTF8')),'hex');
  b text := encode(sha256(convert_to(gen_random_uuid()::text,'UTF8')),'hex');
  c text := encode(sha256(convert_to(gen_random_uuid()::text,'UTF8')),'hex');
  ca text; cb text; cc text; res jsonb; send_args jsonb; read_args jsonb; mid bigint;
  payload bytea := convert_to('// Estudio 🌙' || repeat('x',520000),'UTF8');
  encoded text := replace(encode(payload,'base64'),E'\n','');
  wire text := 'ERIEXT1:file:' || encode(sha256(payload),'hex') || ':YQ==';
begin
  assert not has_function_privilege('anon','public.eri_chat_extension(text,text,text,jsonb)','EXECUTE');
  assert not has_function_privilege('authenticated','public.eri_chat_extension(text,text,text,jsonb)','EXECUTE');
  assert not has_table_privilege('authenticated','eri_social.extension_files','SELECT');
  ca:=public.eri_community(a,null,'enable','{"name":"A","color":1}')->>'code';
  cb:=public.eri_community(b,null,'enable','{"name":"B","color":2}')->>'code';
  cc:=public.eri_community(c,null,'enable','{"name":"C","color":3}')->>'code';
  send_args:=jsonb_build_object('target',cb,'clientId',left(a,32),'message',wire,'file',encoded);
  assert public.eri_chat_extension(a,null,'share_extension',send_args)->>'status'='not_friends';
  perform public.eri_community(b,null,'request',jsonb_build_object('target',ca));
  perform public.eri_community(a,null,'accept',jsonb_build_object('target',cb));
  perform public.eri_community(c,null,'request',jsonb_build_object('target',ca));
  perform public.eri_community(a,null,'accept',jsonb_build_object('target',cc));
  assert public.eri_chat_extension(a,null,'share_extension',send_args||'{"file":"YQ=="}')->>'status'='invalid';
  assert public.eri_chat_extension(a,null,'share_extension',send_args||'{"file":"!!!!"}')->>'status'='invalid';
  assert public.eri_community(b,null,'chat',jsonb_build_object('target',ca))->'messages'='[]'::jsonb;
  res:=public.eri_chat_extension(a,null,'share_extension',send_args);
  assert res->>'status'='ok';
  mid:=(res->>'id')::bigint;
  assert public.eri_chat_extension(a,null,'share_extension',send_args)=res;
  assert public.eri_chat_extension(a,null,'share_extension',send_args||jsonb_build_object('target',cc))->>'status'='changed';
  res:=public.eri_community(b,null,'chat',jsonb_build_object('target',ca));
  assert jsonb_array_length(res->'messages')=1 and res#>>'{messages,0,text}'=wire and length(res::text)<1000;
  read_args:=jsonb_build_object('target',ca,'id',mid);
  assert public.eri_chat_extension(b,a,'get_extension',read_args)->>'status'='revoked';
  assert public.eri_chat_extension(c,null,'get_extension',read_args)->>'status'='unavailable';
  assert public.eri_chat_extension(a,null,'get_extension',read_args||jsonb_build_object('target',cb))->>'status'='unavailable';
  assert public.eri_chat_extension(b,null,'get_extension',read_args)->>'file'=encoded;
  update eri_social.messages set sent_at=now()-interval '31 days' where id=mid;
  assert public.eri_chat_extension(b,null,'get_extension',read_args)->>'status'='unavailable';
  perform public.eri_community(a,null,'remove',jsonb_build_object('target',cb,'kind','friend'));
  assert public.eri_chat_extension(b,null,'get_extension',read_args)->>'status'='not_friends';
  assert not exists (select from eri_social.extension_files where message_id=mid);
end;
$test$;

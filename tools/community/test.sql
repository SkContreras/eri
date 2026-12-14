-- Run in a transaction ending in ROLLBACK. Synthetic actors only.
do $test$
declare
 a text:=encode(sha256(convert_to(gen_random_uuid()::text,'UTF8')),'hex');
 b text:=encode(sha256(convert_to(gen_random_uuid()::text,'UTF8')),'hex');
 d text:=repeat('a',64); other text:=repeat('b',64);
 first_card jsonb; second_card jsonb; output jsonb;
 t jsonb:=jsonb_build_object('ticket',repeat('a',64),'label','Test B');
 args jsonb:=jsonb_build_object('sealed',repeat('A',48),'label','Test A');
 room text:=replace(gen_random_uuid()::text,'-','');
begin
 assert public.eri_devices(a,d,'create',args)->>'status'='ok';
 assert public.eri_devices(b,d,'create',args)->>'status'='ok';
 assert public.eri_devices(a,other,'read','{}')->>'status'='revoked';
 perform public.eri_devices(a,d,'ticket',t);
 assert public.eri_devices(a,other,'enroll',t)->>'status'='ok';
 assert public.eri_devices(a,repeat('c',64),'enroll',t)->>'status'='expired';
 output:=public.eri_devices(a,d,'devices','{}');
 assert jsonb_array_length(output->'devices')=2;
 perform public.eri_devices(a,d,'revoke',output->'devices'->1);
 assert public.eri_devices(a,other,'read','{}')->>'status'='revoked';
 first_card:=public.eri_social_action(a,d,'enable','{"name":"Demo A","color":0}');
 second_card:=public.eri_social_action(b,d,'enable','{"name":"Demo B","color":1}');
 assert public.eri_social_action(a,other,'list','{}')->>'status'='revoked';
 output:=public.eri_social_action(a,d,'request',jsonb_build_object('target',second_card->>'code'));
 assert output#>>'{contacts,0,kind}'='sent';
 assert public.eri_social_action(a,d,'accept',jsonb_build_object('target',second_card->>'code'))->>'status'='unknown';
 assert public.eri_social_action(a,d,'invite',jsonb_build_object('target',second_card->>'code','room',room))->>'status'='not_friends';
 perform public.eri_social_action(b,d,'accept',jsonb_build_object('target',first_card->>'code'));
 perform public.eri_social_action(b,d,'visible','{"show":true}');
 perform public.eri_party_roster(encode(sha256(convert_to(room,'UTF8')),'hex'),d,'host',null,0,null);
 output:=public.eri_social_action(a,d,'invite',jsonb_build_object('target',second_card->>'code','room',room));
 assert output#>>'{contacts,0,online}'='true';
 assert public.eri_social_action(b,d,'list','{}')#>>'{contacts,0,room}'=room;
 perform public.eri_social_action(a,d,'remove',jsonb_build_object('kind','friend','target',second_card->>'code'));
 assert public.eri_social_action(b,d,'list','{}')->'contacts'='[]'::jsonb;
 perform public.eri_devices(a,d,'erase','{"revision":1}');
 assert not exists(select from eri_social.cards where actor=a);
 perform public.eri_social_action(b,d,'delete_card','{}');
 assert not exists(select from eri_social.owners where actor=b);
end;
$test$;
select 'devices, contacts, invitations, privacy and cleanup passed' as result;

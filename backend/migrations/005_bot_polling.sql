-- Apply after 004. No users, messages or chats are removed.
begin;
alter table pingr_private.bot_connections add column if not exists mode text not null default 'webhook';
alter table pingr_private.bot_connections add column if not exists token_hash text;
create unique index if not exists pingr_bot_token_hash on pingr_private.bot_connections(token_hash) where token_hash is not null;

create or replace function public.pingr_bot_new(p_username text,p_name text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_actor bigint:=pingr_private.actor(); v_id bigint; v_token text;
begin
 if p_username !~ '^[a-z][a-z0-9_]{2,23}$' or right(p_username,3)<>'bot' then raise exception 'Имя бота: 3–24 символа a–z, 0–9, _, в конце bot'; end if;
 perform id from pingr_private.profiles where id=v_actor for update;
 if (select count(*) from pingr_private.bot_connections where owner_id=v_actor)>=20 then raise exception 'Лимит: 20 ботов'; end if;
 v_token:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
 insert into pingr_private.profiles(username,display_name,avatar_path,is_bot) values(p_username,btrim(p_name),'preset/0',true) returning id into v_id;
 insert into pingr_private.bot_connections(bot_id,owner_id,endpoint,api_key,mode,token_hash)
 values(v_id,v_actor,'','','poll',encode(sha256(convert_to(v_token,'UTF8')),'hex'));
 return jsonb_build_object('id',v_id,'username',p_username,'display_name',btrim(p_name),'is_bot',true,'token',v_token);
end $$;
create or replace function public.pingr_bot_token(p_bot bigint) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_token text;
begin
 v_token:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
 update pingr_private.bot_connections set token_hash=encode(sha256(convert_to(v_token,'UTF8')),'hex'),mode='poll',endpoint='',api_key=''
 where bot_id=p_bot and owner_id=pingr_private.actor();
 if not found then raise exception 'Бот недоступен' using errcode='42501'; end if;
 return jsonb_build_object('id',p_bot,'token',v_token);
end $$;
create or replace function public.pingr_bot_toggle(p_bot bigint,p_enabled boolean) returns void
language plpgsql security definer set search_path='' as $$
begin
 update pingr_private.bot_connections set enabled=p_enabled where bot_id=p_bot and owner_id=pingr_private.actor();
 if not found then raise exception 'Бот недоступен' using errcode='42501'; end if;
end $$;
create or replace function public.pingr_my_bots() returns jsonb
language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'username',p.username,'display_name',p.display_name,'is_bot',true,'mode',b.mode,'enabled',b.enabled) order by p.id),'[]'::jsonb)
 from pingr_private.bot_connections b join pingr_private.profiles p on p.id=b.bot_id where b.owner_id=pingr_private.actor();
$$;

-- Bot tokens never authenticate as a human Supabase account. Only the server
-- function can call these helpers; SQL and previous migrations cannot expose them.
create or replace function pingr_private.bot_actor(p_hash text) returns bigint
language plpgsql stable security definer set search_path='' as $$
declare v_id bigint;
begin
 select bot_id into v_id from pingr_private.bot_connections where token_hash=p_hash and mode='poll' and enabled;
 if v_id is null then raise exception 'Invalid bot token' using errcode='28000'; end if;
 return v_id;
end $$;
revoke all on function pingr_private.bot_actor(text) from public,anon,authenticated;
create or replace function public.relay_bot_me(p_hash text) returns jsonb
language sql stable security definer set search_path='' as $$
 select jsonb_build_object('id',id,'username',username,'display_name',display_name,'is_bot',true) from pingr_private.profiles where id=pingr_private.bot_actor(p_hash);
$$;
create or replace function public.relay_updates(p_hash text,p_offset bigint default 0,p_limit integer default 100) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare v_bot bigint:=pingr_private.bot_actor(p_hash);
begin
 if p_offset<0 or p_limit not between 1 and 100 then raise exception 'Invalid offset or limit'; end if;
 return coalesce((select jsonb_agg(to_jsonb(t) order by message_id) from (
 select m.id message_id,m.chat_id,m.sender_id user_id,p.username,m.text,m.timestamp
 from pingr_private.messages m join pingr_private.chats c on c.id=m.chat_id
 join pingr_private.profiles p on p.id=m.sender_id
 where v_bot in (c.a,c.b) and m.sender_id<>v_bot and not p.is_bot
 and m.id>=p_offset and pingr_private.visible(m.id,m.sender_id)
 order by m.id limit p_limit
 ) t),'[]'::jsonb);
end $$;
create or replace function public.relay_bot_send(p_hash text,p_chat bigint,p_text text,p_request uuid,p_reply bigint default null) returns bigint
language plpgsql security definer set search_path='' as $$
declare v_bot bigint:=pingr_private.bot_actor(p_hash); v_id bigint; v_old pingr_private.messages;
begin
 if p_request is null or p_text is null or btrim(p_text)='' or char_length(p_text)>20000 then raise exception 'Invalid reply'; end if;
 if not exists(select 1 from pingr_private.chats c where c.id=p_chat and v_bot in (c.a,c.b)
 and exists(select 1 from pingr_private.messages m join pingr_private.profiles p on p.id=m.sender_id
 where m.chat_id=c.id and not p.is_bot and pingr_private.visible(m.id,m.sender_id))) then
 raise exception 'Chat unavailable' using errcode='42501'; end if;
 if p_reply is not null and not exists(select 1 from pingr_private.messages m where m.id=p_reply and m.chat_id=p_chat and m.deleted=0) then raise exception 'Reply unavailable' using errcode='42501'; end if;
 -- Serialize quota and nonce retries for this bot.
 perform id from pingr_private.profiles where id=v_bot for update;
 select * into v_old from pingr_private.messages where sender_id=v_bot and nonce=p_request;
 if found then
   if v_old.chat_id<>p_chat or v_old.text<>p_text or v_old.reply_id is distinct from p_reply then raise exception 'Request id already used'; end if;
   return v_old.id;
 end if;
 if (select count(*) from pingr_private.messages where sender_id=v_bot and timestamp>(extract(epoch from now())*1000)::bigint-60000)>=60 then raise exception 'Bot rate limit'; end if;
 insert into pingr_private.messages(chat_id,sender_id,text,nonce,reply_id) values(p_chat,v_bot,p_text,p_request,p_reply) returning id into v_id;
 return v_id;
end $$;
revoke all on function public.relay_bot_me(text),public.relay_updates(text,bigint,integer),public.relay_bot_send(text,bigint,text,uuid,bigint) from public,anon,authenticated;
grant execute on function public.relay_bot_me(text),public.relay_updates(text,bigint,integer),public.relay_bot_send(text,bigint,text,uuid,bigint) to service_role;
revoke all on function public.pingr_bot_new(text,text),public.pingr_bot_token(bigint),public.pingr_bot_toggle(bigint,boolean) from public,anon,authenticated;
grant execute on function public.pingr_bot_new(text,text),public.pingr_bot_token(bigint),public.pingr_bot_toggle(bigint,boolean) to authenticated;
-- Keep old RPC names inert even if an old migration re-grants pingr_*.
create or replace function public.pingr_bot_create(p_username text,p_name text,p_url text,p_api text) returns jsonb
language plpgsql security definer set search_path='' as $$ begin raise exception 'Обновите Pingr: URL и токен теперь выдаёт PingrFather'; end $$;
create or replace function public.pingr_bot_update(p_bot bigint,p_url text,p_api text default null,p_enabled boolean default true) returns void
language plpgsql security definer set search_path='' as $$ begin raise exception 'Обновите Pingr: управление ботами перешло на новый API'; end $$;
-- Revoke the deprecated webhook relay: polling does not contact external URLs.
revoke all on function public.relay_claim(bigint,uuid),public.relay_finish(bigint,text),public.relay_fail(bigint) from service_role;
notify pgrst,'reload schema';
commit;

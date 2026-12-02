-- Apply after 001, 002, 003. Additive; existing users and chats are preserved.
begin;
alter table pingr_private.profiles alter column auth_id drop not null;
alter table pingr_private.profiles add column if not exists is_bot boolean not null default false;
do $$ begin
 if not exists(select 1 from pg_constraint where conname='pingr_profile_identity' and conrelid='pingr_private.profiles'::regclass) then
 alter table pingr_private.profiles add constraint pingr_profile_identity check((is_bot and auth_id is null) or (not is_bot and auth_id is not null));
 end if;
end $$;
create table if not exists pingr_private.bot_connections (
 bot_id bigint primary key references pingr_private.profiles(id) on delete cascade,
 owner_id bigint not null references pingr_private.profiles(id) on delete cascade,
 endpoint text not null,
 api_key text not null,
 enabled boolean not null default true
);
create table if not exists pingr_private.bot_deliveries (
 message_id bigint primary key references pingr_private.messages(id) on delete cascade,
 bot_id bigint not null references pingr_private.profiles(id) on delete cascade,
 state text not null check(state in ('processing','done','failed')),
 attempts integer not null default 1,
 updated_at timestamptz not null default now(),
 created_at timestamptz not null default now()
);
alter table pingr_private.bot_connections enable row level security;
alter table pingr_private.bot_deliveries enable row level security;
revoke all on pingr_private.bot_connections,pingr_private.bot_deliveries from public,anon,authenticated;

create or replace function public.pingr_bot_create(p_username text,p_name text,p_url text,p_api text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_actor bigint:=pingr_private.actor(); v_id bigint;
begin
 if p_username !~ '^[a-z][a-z0-9_]{2,23}$' or right(p_username,3)<>'bot' then raise exception 'Имя бота: 3–24 символа a–z, 0–9, _, в конце bot'; end if;
 if p_url !~ '^https://[a-zA-Z0-9.-]+(:443)?(/[^?#[:space:]]*)?$' or char_length(p_url)>2048 then raise exception 'Укажите HTTPS URL без ключа и параметров'; end if;
 if p_api is null or (char_length(p_api) not between 16 and 4096 or p_api !~ '^[!-~]+$') then raise exception 'API-ключ: 16–4096 печатных ASCII-символов'; end if;
 -- Serialize the quota across concurrent creations by the same owner.
 perform id from pingr_private.profiles where id=v_actor for update;
 if (select count(*) from pingr_private.bot_connections where owner_id=v_actor)>=20 then raise exception 'Лимит: 20 ботов'; end if;
 insert into pingr_private.profiles(username,display_name,avatar_path,is_bot) values(p_username,btrim(p_name),'preset/0',true) returning id into v_id;
 insert into pingr_private.bot_connections(bot_id,owner_id,endpoint,api_key) values(v_id,v_actor,p_url,p_api);
 return jsonb_build_object('id',v_id,'username',p_username,'display_name',btrim(p_name),'is_bot',true);
end $$;
create or replace function public.pingr_my_bots() returns jsonb
language sql stable security definer set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'username',p.username,'display_name',p.display_name,'is_bot',true,'endpoint',b.endpoint,'enabled',b.enabled) order by p.id),'[]'::jsonb)
 from pingr_private.bot_connections b join pingr_private.profiles p on p.id=b.bot_id where b.owner_id=pingr_private.actor();
$$;
create or replace function public.pingr_bot_update(p_bot bigint,p_url text,p_api text default null,p_enabled boolean default true) returns void
language plpgsql security definer set search_path='' as $$
begin
 if p_url !~ '^https://[a-zA-Z0-9.-]+(:443)?(/[^?#[:space:]]*)?$' or char_length(p_url)>2048 then raise exception 'Укажите HTTPS URL без ключа и параметров'; end if;
 if p_api is not null and (char_length(p_api) not between 16 and 4096 or p_api !~ '^[!-~]+$') then raise exception 'API-ключ: 16–4096 печатных ASCII-символов'; end if;
 update pingr_private.bot_connections set endpoint=p_url,api_key=coalesce(p_api,api_key),enabled=p_enabled where bot_id=p_bot and owner_id=pingr_private.actor();
 if not found then raise exception 'Бот недоступен' using errcode='42501'; end if;
end $$;

-- Service-only helpers deliberately do NOT use the pingr_ prefix: older
-- migrations grant pingr_* to authenticated. Their re-run cannot expose keys.
create or replace function public.relay_claim(p_message bigint,p_auth uuid) returns jsonb
language plpgsql security definer set search_path='' as $$
declare m pingr_private.messages; b pingr_private.bot_connections; u pingr_private.profiles; d pingr_private.bot_deliveries; c pingr_private.chats;
begin
 select * into m from pingr_private.messages where id=p_message for update;
 if not found or m.deleted=1 then raise exception 'Сообщение недоступно' using errcode='42501'; end if;
 select * into u from pingr_private.profiles where id=m.sender_id and auth_id=p_auth and not is_bot;
 if not found or not pingr_private.visible(m.id,u.id) then raise exception 'Сообщение недоступно' using errcode='42501'; end if;
 select ch.* into c from pingr_private.chats ch where ch.id=m.chat_id and u.id in (ch.a,ch.b);
 if not found then raise exception 'Диалог недоступен' using errcode='42501'; end if;
 select * into b from pingr_private.bot_connections where bot_id=case when c.a=u.id then c.b else c.a end;
 if not found or not b.enabled then raise exception 'Бот выключен или недоступен'; end if;
 select * into d from pingr_private.bot_deliveries where message_id=m.id;
 if found then
   if d.state='done' then return jsonb_build_object('status','done'); end if;
   if d.updated_at>now()-interval '35 seconds' and d.state='processing' then return jsonb_build_object('status','busy'); end if;
   if d.attempts>=5 or d.updated_at>now()-interval '5 seconds' then raise exception 'Повторите запрос позже'; end if;
 end if;
 perform id from pingr_private.profiles where id=u.id for update;
 if (select count(*) from pingr_private.bot_deliveries x join pingr_private.messages y on y.id=x.message_id where y.sender_id=u.id and x.created_at>now()-interval '1 minute')>=20 and d.message_id is null then raise exception 'Лимит запросов боту. Подождите минуту'; end if;
 insert into pingr_private.bot_deliveries(message_id,bot_id,state) values(m.id,b.bot_id,'processing')
 on conflict(message_id) do update set state='processing',attempts=pingr_private.bot_deliveries.attempts+1,updated_at=now();
 return jsonb_build_object('status','deliver','url',b.endpoint,'api_key',b.api_key,'message_id',m.id,'chat_id',m.chat_id,'bot_id',b.bot_id,'user_id',u.id,'username',u.username,'text',m.text);
end $$;
create or replace function public.relay_finish(p_message bigint,p_text text) returns void
language plpgsql security definer set search_path='' as $$
declare m pingr_private.messages; d pingr_private.bot_deliveries; v_nonce uuid;
begin
 select * into m from pingr_private.messages where id=p_message for update;
 select * into d from pingr_private.bot_deliveries where message_id=p_message;
 if not found then raise exception 'Запрос не найден'; end if;
 if d.state='done' then return; end if;
 if p_text is null or btrim(p_text)='' or char_length(p_text)>20000 then raise exception 'Некорректный ответ бота'; end if;
 if m.deleted=0 and exists(select 1 from pingr_private.bot_connections where bot_id=d.bot_id and enabled) then
 v_nonce:=md5('pingr-bot-reply:'||p_message::text)::uuid;
 insert into pingr_private.messages(chat_id,sender_id,text,nonce,reply_id) values(m.chat_id,d.bot_id,p_text,v_nonce,m.id) on conflict(sender_id,nonce) do nothing;
 end if;
 update pingr_private.bot_deliveries set state='done',updated_at=now() where message_id=p_message;
end $$;
create or replace function public.relay_fail(p_message bigint) returns void
language sql security definer set search_path='' as $$
 update pingr_private.bot_deliveries set state='failed',updated_at=now() where message_id=p_message and state='processing';
$$;
revoke all on function public.relay_claim(bigint,uuid),public.relay_finish(bigint,text),public.relay_fail(bigint) from public,anon,authenticated;
grant execute on function public.relay_claim(bigint,uuid),public.relay_finish(bigint,text),public.relay_fail(bigint) to service_role;
revoke all on function public.pingr_bot_create(text,text,text,text),public.pingr_my_bots(),public.pingr_bot_update(bigint,text,text,boolean) from public,anon,authenticated;
grant execute on function public.pingr_bot_create(text,text,text,text),public.pingr_my_bots(),public.pingr_bot_update(bigint,text,text,boolean) to authenticated;
create or replace function public.pingr_people(p_query text default '') returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_actor bigint := pingr_private.actor(); v_query text := lower(btrim(p_query,' @'));
begin
  return coalesce((select jsonb_agg(to_jsonb(t)) from (
    select p.id,p.username,p.display_name,p.avatar_path,p.is_bot,''::text email
    from pingr_private.profiles p
    where (v_query='' and (p.id=v_actor or exists(select 1 from pingr_private.chats c
        where v_actor in (c.a,c.b) and p.id in (c.a,c.b))))
      or (char_length(v_query)>=3 and left(p.username,char_length(v_query))=v_query)
    order by p.username limit case when v_query='' then 2147483647 else 50 end
  ) t),'[]'::jsonb);
end $$;

create or replace function public.pingr_chats(p_query text default '') returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_actor bigint := pingr_private.actor();
begin
  return coalesce((select jsonb_agg(to_jsonb(t) - 'last_id' order by is_self desc,last_id desc nulls last,id desc)
    from (
      select c.id,(c.a=c.b)::integer is_self,
        case when c.a=c.b then 'Избранное' else p.display_name end title,
        p.id peer_id,p.is_bot,
        (select count(*) from pingr_private.messages m where m.chat_id=c.id and pingr_private.visible(m.id,v_actor)
          and m.sender_id<>v_actor and m.is_read=0) unread,
        coalesce((select coalesce(nullif(m.text,''),'Вложение') from pingr_private.messages m
          where m.chat_id=c.id and pingr_private.visible(m.id,v_actor) order by m.id desc limit 1),'') preview,
        (select max(m.id) from pingr_private.messages m where m.chat_id=c.id and pingr_private.visible(m.id,v_actor)) last_id
      from pingr_private.chats c join pingr_private.profiles p
        on p.id=case when c.a=v_actor then c.b else c.a end
      where v_actor in (c.a,c.b) and (btrim(p_query)='' or
        strpos(lower(case when c.a=c.b then 'Избранное' else p.display_name end),lower(btrim(p_query)))>0 or
        exists(select 1 from pingr_private.messages m where m.chat_id=c.id and pingr_private.visible(m.id,v_actor)
          and strpos(lower(m.text),lower(btrim(p_query)))>0))
    ) t),'[]'::jsonb);
end $$;
notify pgrst,'reload schema';
commit;

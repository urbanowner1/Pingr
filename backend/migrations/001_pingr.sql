-- Run once in a NEW Supabase project's SQL Editor as postgres.
-- App data is private. The client can execute only the checked RPC functions.
begin;
create schema pingr_private;
revoke all on schema pingr_private from public;

create table pingr_private.profiles (
  id bigint generated always as identity primary key,
  auth_id uuid not null unique references auth.users(id) on delete cascade,
  username text not null unique check (
    username = lower(username) and username ~ '^[[:alnum:]_]{3,24}$'),
  display_name text not null check (char_length(btrim(display_name)) between 1 and 80),
  avatar_path text not null check (avatar_path ~ '^preset/[0-4]$')
);
create table pingr_private.chats (
  id bigint generated always as identity primary key,
  a bigint not null references pingr_private.profiles(id) on delete cascade,
  b bigint not null references pingr_private.profiles(id) on delete cascade,
  unique(a,b), check(a <= b)
);
create table pingr_private.messages (
  id bigint generated always as identity primary key,
  chat_id bigint not null references pingr_private.chats(id) on delete cascade,
  sender_id bigint not null references pingr_private.profiles(id) on delete cascade,
  text text not null default '' check(char_length(text) <= 20000),
  media_path text,
  timestamp bigint not null default (extract(epoch from clock_timestamp()) * 1000)::bigint,
  is_read integer not null default 0 check(is_read in (0,1)),
  reply_id bigint references pingr_private.messages(id) on delete set null,
  nonce uuid not null,
  unique(sender_id,nonce), check(btrim(text) <> '' or media_path is not null)
);
create index pingr_message_order on pingr_private.messages(chat_id,id desc);
create table pingr_private.reactions (
  message_id bigint references pingr_private.messages(id) on delete cascade,
  user_id bigint references pingr_private.profiles(id) on delete cascade,
  emoji text not null check(emoji in ('😊','😂','😍','😮','😢','❤️')),
  primary key(message_id,user_id)
);
create table pingr_private.preferences (
  user_id bigint primary key references pingr_private.profiles(id) on delete cascade,
  value jsonb not null default '{}'
);
create table pingr_private.presence (
  user_id bigint references pingr_private.profiles(id) on delete cascade,
  device uuid not null,
  seen timestamptz not null,
  typing_chat bigint references pingr_private.chats(id) on delete cascade,
  typing_until timestamptz,
  primary key(user_id,device)
);
-- RLS is also enabled as a second boundary. There are no direct app policies.
alter table pingr_private.profiles enable row level security;
alter table pingr_private.chats enable row level security;
alter table pingr_private.messages enable row level security;
alter table pingr_private.reactions enable row level security;
alter table pingr_private.preferences enable row level security;
alter table pingr_private.presence enable row level security;
revoke all on all tables in schema pingr_private from public,anon,authenticated;
revoke all on all sequences in schema pingr_private from public,anon,authenticated;

create function pingr_private.actor() returns bigint
language plpgsql stable security definer set search_path = '' as $$
declare v bigint;
begin
  select id into v from pingr_private.profiles where auth_id = auth.uid();
  if v is null then raise exception 'Войдите в облачный профиль' using errcode='42501'; end if;
  return v;
end $$;

create function pingr_private.member(p_chat bigint) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(select 1 from pingr_private.chats c
    join pingr_private.profiles p on p.id in (c.a,c.b)
    where c.id=p_chat and p.auth_id=auth.uid());
$$;

create function pingr_private.new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
declare v_id bigint;
begin
  insert into pingr_private.profiles(auth_id,username,display_name,avatar_path)
    values(new.id,lower(btrim(new.raw_user_meta_data->>'username')),
      btrim(new.raw_user_meta_data->>'display_name'),
      new.raw_user_meta_data->>'avatar_path') returning id into v_id;
  insert into pingr_private.chats(a,b) values(v_id,v_id);
  return new;
end $$;
create trigger pingr_new_user after insert on auth.users
  for each row execute function pingr_private.new_user();

create function public.pingr_version() returns integer language sql
set search_path = '' as $$ select 1 $$;

create function public.pingr_me() returns jsonb
language sql stable security definer set search_path = '' as $$
  select to_jsonb(t) from (select id,username,display_name,avatar_path,''::text email
    from pingr_private.profiles where id=pingr_private.actor()) t;
$$;

create function public.pingr_people(p_query text default '') returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_actor bigint := pingr_private.actor(); v_query text := lower(btrim(p_query,' @'));
begin
  return coalesce((select jsonb_agg(to_jsonb(t)) from (
    select p.id,p.username,p.display_name,p.avatar_path,''::text email
    from pingr_private.profiles p
    where (v_query='' and (p.id=v_actor or exists(select 1 from pingr_private.chats c
        where v_actor in (c.a,c.b) and p.id in (c.a,c.b))))
      or (char_length(v_query)>=3 and left(p.username,char_length(v_query))=v_query)
    order by p.username limit case when v_query='' then 2147483647 else 50 end
  ) t),'[]'::jsonb);
end $$;

create function public.pingr_direct(p_peer bigint) returns bigint
language plpgsql security definer set search_path = '' as $$
declare v_actor bigint := pingr_private.actor(); v_id bigint;
begin
  if not exists(select 1 from pingr_private.profiles where id=p_peer) then
    raise exception 'Профиль не найден'; end if;
  insert into pingr_private.chats(a,b) values(least(v_actor,p_peer),greatest(v_actor,p_peer))
    on conflict(a,b) do update set a=excluded.a returning id into v_id;
  return v_id;
end $$;

create function public.pingr_chats(p_query text default '') returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_actor bigint := pingr_private.actor();
begin
  return coalesce((select jsonb_agg(to_jsonb(t) - 'last_id' order by is_self desc,last_id desc nulls last,id desc)
    from (
      select c.id,(c.a=c.b)::integer is_self,
        case when c.a=c.b then 'Избранное' else p.display_name end title,
        p.id peer_id,
        (select count(*) from pingr_private.messages m where m.chat_id=c.id
          and m.sender_id<>v_actor and m.is_read=0) unread,
        coalesce((select coalesce(nullif(m.text,''),'Вложение') from pingr_private.messages m
          where m.chat_id=c.id order by m.id desc limit 1),'') preview,
        (select max(m.id) from pingr_private.messages m where m.chat_id=c.id) last_id
      from pingr_private.chats c join pingr_private.profiles p
        on p.id=case when c.a=v_actor then c.b else c.a end
      where v_actor in (c.a,c.b) and (btrim(p_query)='' or
        strpos(lower(case when c.a=c.b then 'Избранное' else p.display_name end),lower(btrim(p_query)))>0 or
        exists(select 1 from pingr_private.messages m where m.chat_id=c.id
          and strpos(lower(m.text),lower(btrim(p_query)))>0))
    ) t),'[]'::jsonb);
end $$;

create function public.pingr_messages(p_chat bigint,p_before bigint default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_actor bigint := pingr_private.actor();
begin
  if not pingr_private.member(p_chat) then raise exception 'Диалог недоступен' using errcode='42501'; end if;
  update pingr_private.messages set is_read=1
    where chat_id=p_chat and sender_id<>v_actor and is_read=0;
  return coalesce((select jsonb_agg(to_jsonb(t) order by id desc) from (
    select m.id,m.chat_id,m.sender_id,m.text,m.media_path,m.timestamp,m.is_read,m.reply_id,
      coalesce(nullif(q.text,''),case when q.media_path is not null then 'Вложение' end) quote,
      (select string_agg(r.emoji,'|' order by r.user_id) from pingr_private.reactions r
        where r.message_id=m.id) reactions
    from pingr_private.messages m left join pingr_private.messages q on q.id=m.reply_id
    where m.chat_id=p_chat and (p_before is null or m.id<p_before)
    order by m.id desc limit 200
  ) t),'[]'::jsonb);
end $$;

create function public.pingr_send(p_chat bigint,p_text text,p_nonce uuid,
  p_media text default null,p_reply bigint default null) returns bigint
language plpgsql security definer set search_path = '' as $$
declare v_actor bigint := pingr_private.actor(); v_id bigint;
begin
  if not pingr_private.member(p_chat) then raise exception 'Диалог недоступен' using errcode='42501'; end if;
  select id into v_id from pingr_private.messages where sender_id=v_actor and nonce=p_nonce;
  if v_id is not null then return v_id; end if;
  if p_reply is not null and not exists(select 1 from pingr_private.messages
    where id=p_reply and chat_id=p_chat) then raise exception 'Цитата недоступна'; end if;
  if p_media is not null and (
    left(p_media,char_length(p_chat::text || '/' || auth.uid()::text || '/' || p_nonce::text || '/'))
      <>p_chat::text || '/' || auth.uid()::text || '/' || p_nonce::text || '/'
    or not exists(select 1 from storage.objects where bucket_id='pingr-files' and name=p_media)
  ) then raise exception 'Вложение недоступно'; end if;
  insert into pingr_private.messages(chat_id,sender_id,text,media_path,reply_id,nonce,is_read)
    values(p_chat,v_actor,p_text,p_media,p_reply,p_nonce,
      (select (a=b)::integer from pingr_private.chats where id=p_chat))
    on conflict(sender_id,nonce) do update set nonce=excluded.nonce returning id into v_id;
  return v_id;
end $$;

create function public.pingr_react(p_chat bigint,p_message bigint,p_emoji text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_actor bigint := pingr_private.actor();
begin
  if not pingr_private.member(p_chat) or not exists(select 1 from pingr_private.messages
    where id=p_message and chat_id=p_chat) then raise exception 'Сообщение недоступно' using errcode='42501'; end if;
  -- Serialize toggles on the message so two simultaneous taps are deterministic.
  perform id from pingr_private.messages where id=p_message for update;
  delete from pingr_private.reactions where message_id=p_message and user_id=v_actor and emoji=p_emoji;
  if not found then
    insert into pingr_private.reactions(message_id,user_id,emoji) values(p_message,v_actor,p_emoji)
      on conflict(message_id,user_id) do update set emoji=excluded.emoji;
  end if;
end $$;

create function public.pingr_preferences() returns jsonb
language sql stable security definer set search_path = '' as $$
  select coalesce((select value from pingr_private.preferences where user_id=pingr_private.actor()),'{}'::jsonb);
$$;
create function public.pingr_save_preferences(p_value jsonb) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if jsonb_typeof(p_value)<>'object' or octet_length(p_value::text)>2048 then
    raise exception 'Некорректные настройки'; end if;
  insert into pingr_private.preferences(user_id,value) values(pingr_private.actor(),p_value)
    on conflict(user_id) do update set value=excluded.value;
end $$;

create function public.pingr_presence(p_device uuid,p_foreground boolean,p_typing bigint default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_actor bigint := pingr_private.actor();
begin
  if p_typing is not null and not pingr_private.member(p_typing) then raise exception 'Диалог недоступен'; end if;
  delete from pingr_private.presence where user_id=v_actor and seen<now()-interval '1 day';
  if p_foreground then
    insert into pingr_private.presence(user_id,device,seen,typing_chat,typing_until)
      values(v_actor,p_device,now(),p_typing,now()+interval '6 seconds')
      on conflict(user_id,device) do update set seen=excluded.seen,
        typing_chat=excluded.typing_chat,typing_until=excluded.typing_until;
  else
    delete from pingr_private.presence where user_id=v_actor and device=p_device;
  end if;
  return coalesce((select jsonb_agg(to_jsonb(t)) from (
    select distinct s.user_id,case when s.typing_until>now() then s.typing_chat end typing_chat
    from pingr_private.presence s where s.seen>now()-interval '45 seconds'
      and s.user_id<>v_actor and exists(select 1 from pingr_private.chats c
        where v_actor in (c.a,c.b) and s.user_id in (c.a,c.b))
  ) t),'[]'::jsonb);
end $$;

-- Private bucket. A file path is chatId/authUid/sendNonce/safeFilename.
insert into storage.buckets(id,name,public,file_size_limit)
  values('pingr-files','pingr-files',false,10485760);
create function pingr_private.object_member(p_name text) returns boolean
language plpgsql stable security definer set search_path = '' as $$
begin
  if split_part(p_name,'/',1) !~ '^[0-9]{1,18}$' then return false; end if;
  return pingr_private.member(split_part(p_name,'/',1)::bigint);
end $$;
create policy pingr_file_read on storage.objects for select to authenticated
  using(bucket_id='pingr-files' and pingr_private.object_member(name));
create policy pingr_file_insert on storage.objects for insert to authenticated
  with check(bucket_id='pingr-files' and pingr_private.object_member(name)
    and split_part(name,'/',2)=auth.uid()::text
    and array_length(string_to_array(name,'/'),1)=4);
-- No UPDATE or DELETE grant. Sent attachments are immutable for all clients.
revoke all on all functions in schema pingr_private from public,anon,authenticated;
grant usage on schema pingr_private to authenticated;
grant execute on function pingr_private.object_member(text) to authenticated;

do $$ declare r record;
begin
  for r in select oid::regprocedure signature from pg_proc where pronamespace='public'::regnamespace
    and proname like 'pingr_%' loop
    execute format('revoke all on function %s from public,anon,authenticated',r.signature);
    execute format('grant execute on function %s to authenticated',r.signature);
  end loop;
end $$;
grant execute on function public.pingr_version() to anon;
notify pgrst,'reload schema';
commit;

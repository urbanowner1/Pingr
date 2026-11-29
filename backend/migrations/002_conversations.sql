-- Apply after 001. Safe to re-run; no chat/account reset.
begin;
alter table pingr_private.messages add column if not exists edited_at bigint;
alter table pingr_private.messages add column if not exists deleted integer not null default 0;
alter table pingr_private.messages add column if not exists pinned integer not null default 0;
create table if not exists pingr_private.hidden_messages (
 message_id bigint references pingr_private.messages(id) on delete cascade,
 user_id bigint references pingr_private.profiles(id) on delete cascade,
 primary key(message_id,user_id));
alter table pingr_private.hidden_messages enable row level security;
revoke all on pingr_private.hidden_messages from public,anon,authenticated;
-- The original nonempty-message constraint must allow redacted tombstones.
do $$ declare c record; begin
 for c in select conname from pg_constraint where conrelid='pingr_private.messages'::regclass
 and contype='c' and pg_get_constraintdef(oid) like '%btrim%' loop
 execute format('alter table pingr_private.messages drop constraint %I',c.conname);
 end loop;
end $$;
alter table pingr_private.messages add constraint pingr_message_content
 check(deleted=1 or btrim(text)<>'' or media_path is not null);

create or replace function pingr_private.visible(p_message bigint,p_actor bigint) returns boolean
language sql stable security definer set search_path='' as $$
 select exists(select 1 from pingr_private.messages m where m.id=p_message and m.deleted=0
 and not exists(select 1 from pingr_private.hidden_messages h where h.message_id=m.id and h.user_id=p_actor));
$$;
create or replace function public.pingr_chats(p_query text default '') returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare v_actor bigint := pingr_private.actor();
begin
  return coalesce((select jsonb_agg(to_jsonb(t) - 'last_id' order by is_self desc,last_id desc nulls last,id desc)
    from (
      select c.id,(c.a=c.b)::integer is_self,
        case when c.a=c.b then 'Избранное' else p.display_name end title,
        p.id peer_id,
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
create or replace function public.pingr_messages(p_chat bigint,p_before bigint default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_actor bigint := pingr_private.actor();
begin
  if not pingr_private.member(p_chat) then raise exception 'Диалог недоступен' using errcode='42501'; end if;
  update pingr_private.messages set is_read=1
    where chat_id=p_chat and sender_id<>v_actor and is_read=0;
  return coalesce((select jsonb_agg(to_jsonb(t) order by id desc) from (
    select m.id,m.chat_id,m.sender_id,case when pingr_private.visible(m.id,v_actor) then m.text else '' end text,
      case when pingr_private.visible(m.id,v_actor) then m.media_path end media_path,
      m.timestamp,m.is_read,m.reply_id,m.edited_at,m.deleted,m.pinned,
      (not pingr_private.visible(m.id,v_actor))::integer hidden,
      case when pingr_private.visible(q.id,v_actor) then coalesce(nullif(q.text,''),case when q.media_path is not null then 'Вложение' end) end quote,
      (select string_agg(r.emoji,'|' order by r.user_id) from pingr_private.reactions r
        where r.message_id=m.id and pingr_private.visible(m.id,v_actor)) reactions
    from pingr_private.messages m left join pingr_private.messages q on q.id=m.reply_id
    where m.chat_id=p_chat and (p_before is null or m.id<p_before)
    order by m.id desc limit 200
  ) t),'[]'::jsonb);
end $$;
create or replace function public.pingr_send(p_chat bigint,p_text text,p_nonce uuid,
  p_media text default null,p_reply bigint default null) returns bigint
language plpgsql security definer set search_path = '' as $$
declare v_actor bigint := pingr_private.actor(); v_id bigint;
begin
  if not pingr_private.member(p_chat) then raise exception 'Диалог недоступен' using errcode='42501'; end if;
  select id into v_id from pingr_private.messages where sender_id=v_actor and nonce=p_nonce;
  if v_id is not null then return v_id; end if;
  if p_reply is not null and not exists(select 1 from pingr_private.messages
    where id=p_reply and chat_id=p_chat and pingr_private.visible(id,v_actor)) then raise exception 'Цитата недоступна'; end if;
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
create or replace function public.pingr_react(p_chat bigint,p_message bigint,p_emoji text) returns void
language plpgsql security definer set search_path = '' as $$
declare v_actor bigint := pingr_private.actor();
begin
  if not pingr_private.member(p_chat) or not exists(select 1 from pingr_private.messages
    where id=p_message and chat_id=p_chat and pingr_private.visible(id,v_actor)) then raise exception 'Сообщение недоступно' using errcode='42501'; end if;
  -- Serialize toggles on the message so two simultaneous taps are deterministic.
  perform id from pingr_private.messages where id=p_message for update;
  delete from pingr_private.reactions where message_id=p_message and user_id=v_actor and emoji=p_emoji;
  if not found then
    insert into pingr_private.reactions(message_id,user_id,emoji) values(p_message,v_actor,p_emoji)
      on conflict(message_id,user_id) do update set emoji=excluded.emoji;
  end if;
end $$;

create or replace function public.pingr_edit(p_chat bigint,p_message bigint,p_text text) returns void
language plpgsql security definer set search_path='' as $$
declare v_actor bigint := pingr_private.actor(); v pingr_private.messages;
begin
 if not pingr_private.member(p_chat) then raise exception 'Диалог недоступен' using errcode='42501'; end if;
 select * into v from pingr_private.messages where id=p_message and chat_id=p_chat for update;
 if not found or not pingr_private.visible(p_message,v_actor) or v.sender_id<>v_actor then raise exception 'Сообщение недоступно' using errcode='42501'; end if;
 if char_length(p_text)>20000 or (btrim(p_text)='' and v.media_path is null) then raise exception 'Введите текст до 20 000 символов'; end if;
 update pingr_private.messages set text=p_text,edited_at=(extract(epoch from clock_timestamp())*1000)::bigint where id=p_message;
end $$;

create or replace function public.pingr_delete(p_chat bigint,p_message bigint,p_everyone boolean default false) returns void
language plpgsql security definer set search_path='' as $$
declare v_actor bigint := pingr_private.actor(); v pingr_private.messages;
begin
 if not pingr_private.member(p_chat) then raise exception 'Диалог недоступен' using errcode='42501'; end if;
 select * into v from pingr_private.messages where id=p_message and chat_id=p_chat for update;
 if not found or not pingr_private.visible(p_message,v_actor) then raise exception 'Сообщение недоступно' using errcode='42501'; end if;
 if p_everyone then
 if v.sender_id<>v_actor then raise exception 'Удалять у всех можно только свои сообщения' using errcode='42501'; end if;
 update pingr_private.messages set deleted=1,pinned=0,text='',media_path=null where id=p_message;
 delete from pingr_private.reactions where message_id=p_message;
 else
 insert into pingr_private.hidden_messages(message_id,user_id) values(p_message,v_actor) on conflict do nothing;
 end if;
end $$;

create or replace function public.pingr_pin(p_chat bigint,p_message bigint,p_pinned boolean) returns void
language plpgsql security definer set search_path='' as $$
declare v_actor bigint := pingr_private.actor(); v pingr_private.messages;
begin
 if not pingr_private.member(p_chat) then raise exception 'Диалог недоступен' using errcode='42501'; end if;
 select * into v from pingr_private.messages where id=p_message and chat_id=p_chat for update;
 if not found or not pingr_private.visible(p_message,v_actor) then raise exception 'Сообщение недоступно' using errcode='42501'; end if;
 update pingr_private.messages set pinned=p_pinned::integer where id=p_message;
end $$;

create or replace function public.pingr_pins(p_chat bigint) returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_actor bigint := pingr_private.actor();
begin
 if not pingr_private.member(p_chat) then raise exception 'Диалог недоступен' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(to_jsonb(m) - 'nonce' order by m.id desc)
 from pingr_private.messages m where m.chat_id=p_chat and m.pinned=1
 and pingr_private.visible(m.id,v_actor)),'[]'::jsonb);
end $$;
-- Remove Storage access to attachments hidden or deleted for this actor.
-- The uploader can still verify an uncommitted upload after a network timeout.
create or replace function pingr_private.object_read(p_name text) returns boolean
language plpgsql stable security definer set search_path='' as $$
declare v_actor bigint := pingr_private.actor();
begin
 if not pingr_private.object_member(p_name) then return false; end if;
 return exists(select 1 from pingr_private.messages m where m.media_path=p_name and pingr_private.visible(m.id,v_actor))
 or (split_part(p_name,'/',2)=auth.uid()::text and not exists(
 select 1 from pingr_private.messages m where m.sender_id=v_actor and m.nonce::text=split_part(p_name,'/',3)));
end $$;
drop policy if exists pingr_file_read on storage.objects;
create policy pingr_file_read on storage.objects for select to authenticated
 using(bucket_id='pingr-files' and pingr_private.object_read(name));
revoke all on function pingr_private.object_read(text) from public,anon,authenticated;
grant execute on function pingr_private.object_read(text) to authenticated;
-- Existing clients can still send and read. New operations require this migration.
revoke all on function pingr_private.visible(bigint,bigint) from public,anon,authenticated;
do $$ declare r record; begin
 for r in select oid::regprocedure signature from pg_proc where pronamespace='public'::regnamespace and proname like 'pingr_%' loop
 execute format('revoke all on function %s from public,anon,authenticated',r.signature);
 execute format('grant execute on function %s to authenticated',r.signature);
 end loop;
end $$;
grant execute on function public.pingr_version() to anon;
notify pgrst,'reload schema';
commit;

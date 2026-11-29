-- Additive update after 001 and 002. Existing profiles/messages are preserved.
begin;
create table if not exists pingr_private.scheduled (
 id bigint generated always as identity primary key,
 chat_id bigint not null references pingr_private.chats(id),
 sender_id bigint not null references pingr_private.profiles(id),
 text text not null check(char_length(text) between 1 and 20000 and btrim(text)<>''),
 due_at timestamptz not null,
 nonce uuid not null unique,
 state text not null default 'pending' check(state in ('pending','sent','cancelled')));
create index if not exists pingr_scheduled_due on pingr_private.scheduled(due_at) where state='pending';
alter table pingr_private.scheduled enable row level security;
revoke all on pingr_private.scheduled from public,anon,authenticated;

create or replace function public.pingr_schedule(p_chat bigint,p_text text,p_due bigint,p_nonce uuid) returns bigint
language plpgsql security definer set search_path='' as $$
declare v_actor bigint:=pingr_private.actor(); v_id bigint;
begin
 if not pingr_private.member(p_chat) then raise exception 'Диалог недоступен' using errcode='42501'; end if;
 select id into v_id from pingr_private.scheduled where nonce=p_nonce and sender_id=v_actor;
 if v_id is not null then return v_id; end if;
 if to_timestamp(p_due/1000.0) < now()+interval '5 seconds' or to_timestamp(p_due/1000.0)>now()+interval '366 days' then raise exception 'Выберите время в пределах года'; end if;
 if (select count(*) from pingr_private.scheduled where sender_id=v_actor and state='pending')>=200 then raise exception 'Не больше 200 отложенных сообщений'; end if;
 insert into pingr_private.scheduled(chat_id,sender_id,text,due_at,nonce) values(p_chat,v_actor,p_text,to_timestamp(p_due/1000.0),p_nonce)
 on conflict(nonce) do update set nonce=excluded.nonce where pingr_private.scheduled.sender_id=v_actor returning id into v_id;
 if v_id is null then raise exception 'Сообщение недоступно' using errcode='42501'; end if;
 return v_id;
end $$;
create or replace function public.pingr_scheduled(p_chat bigint) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare v_actor bigint:=pingr_private.actor();
begin
 if not pingr_private.member(p_chat) then raise exception 'Диалог недоступен' using errcode='42501'; end if;
 return coalesce((select jsonb_agg(jsonb_build_object('id',id,'text',text,'due',(extract(epoch from due_at)*1000)::bigint) order by due_at) from pingr_private.scheduled where chat_id=p_chat and sender_id=v_actor and state='pending'),'[]'::jsonb);
end $$;
create or replace function public.pingr_cancel_scheduled(p_id bigint) returns void
language plpgsql security definer set search_path='' as $$
begin
 update pingr_private.scheduled set state='cancelled' where id=p_id and sender_id=pingr_private.actor() and state='pending';
 if not found then raise exception 'Отложенное сообщение недоступно' using errcode='42501'; end if;
end $$;
create or replace function pingr_private.deliver_due() returns void
language plpgsql security definer set search_path='' as $$
declare r record;
begin
 for r in select * from pingr_private.scheduled where state='pending' and due_at<=now() order by due_at for update skip locked limit 500 loop
  insert into pingr_private.messages(chat_id,sender_id,text,nonce,is_read)
   values(r.chat_id,r.sender_id,r.text,r.nonce,(select (a=b)::integer from pingr_private.chats where id=r.chat_id)) on conflict(sender_id,nonce) do nothing;
  update pingr_private.scheduled set state='sent' where id=r.id;
 end loop;
end $$;
revoke all on function pingr_private.deliver_due() from public,anon,authenticated;

-- Notification summaries never mark a conversation as read.
create or replace function public.pingr_events() returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare v_actor bigint:=pingr_private.actor();
begin
 return coalesce((select jsonb_agg(to_jsonb(t)) from (
 select c.id chat_id,p.display_name title,m.id message_id,left(m.text,120) preview
 from pingr_private.chats c join pingr_private.profiles p on p.id=case when c.a=v_actor then c.b else c.a end
 join lateral(select id,text from pingr_private.messages where chat_id=c.id and sender_id<>v_actor and is_read=0 and pingr_private.visible(id,v_actor) order by id desc limit 1)m on true
 where v_actor in(c.a,c.b) order by m.id desc limit 100) t),'[]'::jsonb);
end $$;

create table if not exists pingr_private.calls (
 id bigint generated always as identity primary key,
 chat_id bigint not null references pingr_private.chats(id),
 caller bigint not null references pingr_private.profiles(id),
 callee bigint not null references pingr_private.profiles(id),
 offer text not null check(char_length(offer) between 1 and 200000),
 answer text check(char_length(answer)<=200000),
 status text not null default 'ringing' check(status in ('ringing','accepted','ended','declined')),
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 check(caller<>callee));
create index if not exists pingr_calls_members on pingr_private.calls(callee,updated_at desc);
alter table pingr_private.calls enable row level security;
revoke all on pingr_private.calls from public,anon,authenticated;
create or replace function public.pingr_call_start(p_chat bigint,p_offer text) returns bigint
language plpgsql security definer set search_path='' as $$
declare v_actor bigint:=pingr_private.actor(); v_peer bigint; v_id bigint;
begin
 if not pingr_private.member(p_chat) then raise exception 'Диалог недоступен' using errcode='42501'; end if;
 select case when a=v_actor then b else a end into v_peer from pingr_private.chats where id=p_chat;
 if v_peer=v_actor then raise exception 'Нельзя позвонить себе'; end if;
 perform pg_advisory_xact_lock(hashtextextended('pingr.call.'||least(v_actor,v_peer),0));
 perform pg_advisory_xact_lock(hashtextextended('pingr.call.'||greatest(v_actor,v_peer),0));
 if exists(select 1 from pingr_private.calls where (caller in(v_actor,v_peer) or callee in(v_actor,v_peer)) and status in('ringing','accepted') and updated_at>now()-interval '90 seconds') then raise exception 'Один из участников уже занят'; end if;
 if (select count(*) from pingr_private.calls where caller=v_actor and created_at>now()-interval '1 minute')>=5 then raise exception 'Слишком много звонков. Подождите минуту'; end if;
 insert into pingr_private.calls(chat_id,caller,callee,offer) values(p_chat,v_actor,v_peer,p_offer) returning id into v_id;
 return v_id;
end $$;
create or replace function public.pingr_call_action(p_id bigint,p_action text,p_sdp text default null) returns void
language plpgsql security definer set search_path='' as $$
declare v_actor bigint:=pingr_private.actor(); r pingr_private.calls;
begin
 select * into r from pingr_private.calls where id=p_id for update;
 if not found or v_actor not in(r.caller,r.callee) then raise exception 'Звонок недоступен' using errcode='42501'; end if;
 if p_action='accept' and v_actor=r.callee and r.status='ringing' and r.created_at>now()-interval '90 seconds' and p_sdp is not null then
  update pingr_private.calls set answer=p_sdp,status='accepted',updated_at=now() where id=p_id;
 elsif p_action='decline' and v_actor=r.callee and r.status='ringing' then
  update pingr_private.calls set status='declined',updated_at=now() where id=p_id;
 elsif p_action='end' then
  update pingr_private.calls set status='ended',updated_at=now() where id=p_id;
 elsif p_action='touch' and r.status='accepted' then
  update pingr_private.calls set updated_at=now() where id=p_id;
 else raise exception 'Действие недоступно'; end if;
end $$;
create or replace function public.pingr_calls() returns jsonb
language plpgsql security definer set search_path='' as $$
declare v_actor bigint:=pingr_private.actor();
begin
 update pingr_private.calls set status='ended' where v_actor in(caller,callee) and status in('ringing','accepted') and updated_at<now()-interval '90 seconds';
 return coalesce((select jsonb_agg(to_jsonb(t)) from (
 select id,chat_id,caller,callee,offer,answer,status from pingr_private.calls
 where v_actor in(caller,callee) and updated_at>now()-interval '3 minutes' order by id desc limit 10)t),'[]'::jsonb);
end $$;
revoke all on all sequences in schema pingr_private from public,anon,authenticated;
do $$ declare r record; begin
 for r in select oid::regprocedure signature from pg_proc where pronamespace='public'::regnamespace and proname in('pingr_schedule','pingr_scheduled','pingr_cancel_scheduled','pingr_events','pingr_call_start','pingr_call_action','pingr_calls') loop
 execute format('revoke all on function %s from public,anon,authenticated',r.signature);
 execute format('grant execute on function %s to authenticated',r.signature);
 end loop;
end $$;
notify pgrst,'reload schema';
commit;

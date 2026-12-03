-- Apply after 005. Additive: existing chats, messages and bots are preserved.
--
-- Adds Telegram-like interactive keyboards for bots:
--   * pingr_private.messages.reply_markup stores the inline keyboard JSON that
--     came with a bot message (array of rows, each row is an array of buttons);
--   * pingr_send() accepts p_markup for messages authored by bots;
--   * pingr_callback() delivers a callback press (callback_data) to the bot
--     without echoing the button caption into the chat history;
--   * relay_updates() exposes pending callback presses to the polling bot API.
begin;

alter table pingr_private.messages
  add column if not exists reply_markup jsonb;

-- Guard the payload shape at the storage boundary: it must be a JSON array of
-- non-empty arrays of objects, otherwise the client would silently ignore it.
do $$ begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'pingr_message_markup' and conrelid = 'pingr_private.messages'::regclass
  ) then
    alter table pingr_private.messages
      add constraint pingr_message_markup check (
        reply_markup is null or (
          jsonb_typeof(reply_markup) = 'array' and
          jsonb_array_length(reply_markup) between 1 and 8
        )
      );
  end if;
end $$;

-- Pending callback presses, consumed by the polling bot API. Events are keyed by
-- the bot they belong to and the message the keyboard was attached to.
create table if not exists pingr_private.bot_callbacks (
  id bigint generated always as identity primary key,
  bot_id bigint not null references pingr_private.profiles(id) on delete cascade,
  chat_id bigint not null references pingr_private.chats(id) on delete cascade,
  message_id bigint not null references pingr_private.messages(id) on delete cascade,
  actor_id bigint not null references pingr_private.profiles(id) on delete cascade,
  data text not null check (btrim(data) <> '' and length(data) <= 256),
  created_at bigint not null default (extract(epoch from clock_timestamp()) * 1000)::bigint,
  claimed_at bigint
);
create index if not exists pingr_bot_callback_order
  on pingr_private.bot_callbacks(bot_id, id);
alter table pingr_private.bot_callbacks enable row level security;
revoke all on pingr_private.bot_callbacks from public, anon, authenticated;

-- pingr_send(): same contract as in 002, plus p_markup. A keyboard is accepted
-- only for messages sent by a bot profile; regular users cannot attach one.
create or replace function public.pingr_send(
  p_chat bigint,
  p_text text,
  p_nonce uuid,
  p_media text default null,
  p_reply bigint default null,
  p_markup jsonb default null
) returns bigint
language plpgsql security definer set search_path = '' as $$
declare
  v_actor bigint := pingr_private.actor();
  v_id bigint;
  v_is_bot boolean;
  v_markup jsonb;
begin
  if not pingr_private.member(p_chat) then
    raise exception 'Диалог недоступен' using errcode = '42501';
  end if;
  select id into v_id
    from pingr_private.messages
    where sender_id = v_actor and nonce = p_nonce;
  if v_id is not null then
    return v_id;
  end if;

  v_markup := null;
  if p_markup is not null and jsonb_typeof(p_markup) = 'array' then
    select coalesce(is_bot, false) into v_is_bot
      from pingr_private.profiles where id = v_actor;
    if coalesce(v_is_bot, false) then
      if jsonb_array_length(p_markup) between 1 and 8 then
        v_markup := p_markup;
      end if;
    end if;
  end if;

  if p_reply is not null and not pingr_private.visible(p_reply, v_actor) then
    raise exception 'Сообщение для ответа недоступно' using errcode = '42501';
  end if;

  insert into pingr_private.messages(chat_id, sender_id, text, media_path, reply_id, nonce, reply_markup)
  values (p_chat, v_actor, coalesce(p_text, ''), p_media, p_reply, p_nonce, v_markup)
  returning id into v_id;
  return v_id;
end $$;

-- pingr_callback(): a member presses an inline button under a bot message.
-- The press is queued for the bot; the button caption is never posted to chat.
-- Returns the keyboard message id so the client keeps its spinner in place.
create or replace function public.pingr_callback(
  p_chat bigint,
  p_message bigint,
  p_data text
) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_actor bigint := pingr_private.actor();
  v_bot bigint;
  v_markup jsonb;
begin
  if not pingr_private.member(p_chat) then
    raise exception 'Диалог недоступен' using errcode = '42501';
  end if;
  if p_data is null or btrim(p_data) = '' or length(p_data) > 256 then
    raise exception 'Некорректный callback_data' using errcode = '22023';
  end if;
  select m.sender_id, m.reply_markup into v_bot, v_markup
    from pingr_private.messages m
    where m.id = p_message
      and m.chat_id = p_chat
      and m.deleted = 0
      and not exists (
        select 1 from pingr_private.hidden_messages h
        where h.message_id = m.id and h.user_id = v_actor
      );
  if v_bot is null then
    raise exception 'Сообщение недоступно' using errcode = '42501';
  end if;
  if not exists (select 1 from pingr_private.profiles p where p.id = v_bot and coalesce(p.is_bot, false)) then
    raise exception 'У сообщения нет бота' using errcode = 'P0001';
  end if;
  if v_markup is null then
    raise exception 'У сообщения нет кнопок' using errcode = 'P0001';
  end if;
  -- The data must exist in the stored keyboard; this prevents forging actions.
  if not exists (
    select 1
    from jsonb_array_elements(v_markup) as row_
    cross join jsonb_array_elements(case when jsonb_typeof(row_) = 'array' then row_ else '[]'::jsonb end) as btn
    where jsonb_typeof(btn) = 'object' and btn ->> 'callback' = p_data
  ) then
    raise exception 'Неизвестное действие' using errcode = 'P0001';
  end if;
  insert into pingr_private.bot_callbacks(bot_id, chat_id, message_id, actor_id, data)
  values (v_bot, p_chat, p_message, v_actor, p_data);
  return jsonb_build_object('message', p_message, 'bot', v_bot, 'queued', true);
end $$;

-- pingr_messages(): include reply_markup and hide it from users who cannot see
-- the message body.
create or replace function public.pingr_messages(p_chat bigint, p_before bigint default null) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare v_actor bigint := pingr_private.actor();
begin
  if not pingr_private.member(p_chat) then
    raise exception 'Диалог недоступен' using errcode = '42501';
  end if;
  update pingr_private.messages set is_read = 1
    where chat_id = p_chat and sender_id <> v_actor and is_read = 0;
  return coalesce((
    select jsonb_agg(to_jsonb(t) order by id desc)
    from (
      select m.id, m.chat_id, m.sender_id,
        case when pingr_private.visible(m.id, v_actor) then m.text else '' end text,
        case when pingr_private.visible(m.id, v_actor) then m.media_path end media_path,
        m.timestamp, m.is_read, m.reply_id, m.edited_at, m.deleted, m.pinned,
        case when pingr_private.visible(m.id, v_actor) then m.reply_markup end reply_markup,
        case when q.deleted = 0 and pingr_private.visible(q.id, v_actor)
          then coalesce(nullif(q.text, ''), case when q.media_path is not null then 'Вложение' end)
        end quote,
        (select string_agg(r.emoji, '|' order by r.emoji)
           from pingr_private.reactions r where r.message_id = m.id) reactions
      from pingr_private.messages m
      left join pingr_private.messages q on q.id = m.reply_id
      where m.chat_id = p_chat
        and not exists (
          select 1 from pingr_private.hidden_messages h
          where h.message_id = m.id and h.user_id = v_actor
        )
        and (p_before is null or m.id < p_before)
      order by m.id desc limit 200
    ) t
  ), '[]'::jsonb);
end $$;

-- relay_updates(): expose queued callback presses to the polling bot API as
-- update objects with update_kind = 'callback'. Text messages keep their old
-- shape, so existing bots continue to work unchanged.
create or replace function public.relay_updates(p_hash text, p_offset bigint default 0, p_limit integer default 100)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  v_bot bigint := pingr_private.bot_actor(p_hash);
  v_messages jsonb;
  v_callbacks jsonb;
begin
  if v_bot is null then
    raise exception 'Invalid or disabled bot token' using errcode = '42501';
  end if;
  select coalesce(jsonb_agg(to_jsonb(t) order by id), '[]'::jsonb) into v_messages
  from (
    select m.id update_id, m.chat_id, m.sender_id from_id,
      p.username from_username, p.display_name from_name,
      m.text, m.media_path media, m.reply_id reply_to, m.timestamp,
      'message'::text update_kind
    from pingr_private.messages m
    join pingr_private.profiles p on p.id = m.sender_id
    where m.id > p_offset and m.sender_id <> v_bot and m.deleted = 0
      and exists (
        select 1 from pingr_private.chats c
        where c.id = m.chat_id and (c.a = v_bot or c.b = v_bot)
      )
    order by m.id limit p_limit
  ) t;

  select coalesce(jsonb_agg(to_jsonb(cb) order by id), '[]'::jsonb) into v_callbacks
  from (
    select b.id update_id, b.chat_id, b.actor_id from_id,
      p.username from_username, p.display_name from_name,
      b.message_id, b.data callback_data, b.created_at timestamp,
      'callback'::text update_kind
    from pingr_private.bot_callbacks b
    join pingr_private.profiles p on p.id = b.actor_id
    where b.bot_id = v_bot and b.claimed_at is null
    order by b.id limit p_limit
  ) cb;

  -- Mark delivered callbacks so the next poll does not repeat them.
  update pingr_private.bot_callbacks set claimed_at = (extract(epoch from clock_timestamp()) * 1000)::bigint
    where bot_id = v_bot and claimed_at is null
      and id in (
        select (value ->> 'update_id')::bigint
        from jsonb_array_elements(v_callbacks) value
      );

  return v_messages || v_callbacks;
end $$;

-- Re-apply the grant policy for the touched functions explicitly.
revoke all on function public.pingr_send(bigint, text, uuid, text, bigint, jsonb) from public, anon, authenticated;
revoke all on function public.pingr_callback(bigint, bigint, text) from public, anon, authenticated;
revoke all on function public.pingr_messages(bigint, bigint) from public, anon, authenticated;
revoke all on function public.relay_updates(text, bigint, integer) from public, anon, authenticated;
grant execute on function public.pingr_send(bigint, text, uuid, text, bigint, jsonb) to authenticated;
grant execute on function public.pingr_callback(bigint, bigint, text) to authenticated;
grant execute on function public.pingr_messages(bigint, bigint) to authenticated;
grant execute on function public.relay_updates(text, bigint, integer) to service_role;

notify pgrst, 'reload schema';
commit;

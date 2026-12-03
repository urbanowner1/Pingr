-- Additive update after 007. Existing profiles/messages/preferences are preserved.
-- Adds named settings bundles ("настройки"), device registry, polls with votes.
-- Schema facts probed from the live project:
--   pingr_private.profiles(id bigint, auth_id uuid, ...)
--   pingr_private.chats(id bigint, a bigint, b bigint)   -- direct chat pair
--   pingr_private.messages(id, chat_id, sender_id, text, media_path, timestamp,
--                          is_read, reply_id, nonce, edited_at, deleted, pinned, reply_markup)
begin;

-- 1. Named, versioned, cross-device settings documents.
create table if not exists pingr_private.settings_bundles (
  id bigint generated always as identity primary key,
  owner_id bigint not null references pingr_private.profiles(id) on delete cascade,
  name text not null check (char_length(btrim(name)) between 1 and 64),
  kind text not null default 'custom' check (kind in ('custom','default','preset')),
  value jsonb not null default '{}'::jsonb,
  revision bigint not null default 1,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (owner_id, name)
);
create index if not exists pingr_settings_bundles_owner
  on pingr_private.settings_bundles(owner_id, updated_at desc);

alter table pingr_private.profiles
  add column if not exists active_settings bigint
  references pingr_private.settings_bundles(id) on delete set null;
alter table pingr_private.profiles
  add column if not exists settings_revision bigint not null default 1;

-- 2. Devices attached to an account, so a new device can pull settings.
create table if not exists pingr_private.devices (
  id bigint generated always as identity primary key,
  owner_id bigint not null references pingr_private.profiles(id) on delete cascade,
  device_key text not null check (char_length(device_key) between 8 and 128),
  platform text not null default 'unknown',
  label text not null default '',
  last_seen timestamptz not null default now(),
  created_at timestamptz not null default now(),
  unique (owner_id, device_key)
);
create index if not exists pingr_devices_owner
  on pingr_private.devices(owner_id, last_seen desc);

-- 3. Polls inside chats.
create table if not exists pingr_private.polls (
  id bigint generated always as identity primary key,
  chat_id bigint not null references pingr_private.chats(id) on delete cascade,
  message_id bigint not null unique references pingr_private.messages(id) on delete cascade,
  author_id bigint not null references pingr_private.profiles(id) on delete cascade,
  question text not null check (char_length(btrim(question)) between 1 and 300),
  options jsonb not null check (jsonb_typeof(options) = 'array'),
  multiple boolean not null default false,
  anonymous boolean not null default false,
  closed boolean not null default false,
  created_at timestamptz not null default now()
);
create index if not exists pingr_polls_chat on pingr_private.polls(chat_id);
create index if not exists pingr_polls_message on pingr_private.polls(message_id);

create table if not exists pingr_private.poll_votes (
  poll_id bigint not null references pingr_private.polls(id) on delete cascade,
  voter_id bigint not null references pingr_private.profiles(id) on delete cascade,
  option_index int not null check (option_index >= 0 and option_index < 64),
  created_at timestamptz not null default now(),
  primary key (poll_id, voter_id, option_index)
);
create index if not exists pingr_poll_votes_poll on pingr_private.poll_votes(poll_id);

alter table pingr_private.settings_bundles enable row level security;
alter table pingr_private.devices enable row level security;
alter table pingr_private.polls enable row level security;
alter table pingr_private.poll_votes enable row level security;
revoke all on pingr_private.settings_bundles from public, anon, authenticated;
revoke all on pingr_private.devices from public, anon, authenticated;
revoke all on pingr_private.polls from public, anon, authenticated;
revoke all on pingr_private.poll_votes from public, anon, authenticated;

-- 4. Helpers: current actor and per-chat membership (chats are (a, b) pairs).
create or replace function pingr_private.current_profile()
returns bigint language sql stable security definer
set search_path = pg_catalog, public, pg_temp as $$
  select id from pingr_private.profiles where auth_id = auth.uid();
$$;

create or replace function pingr_private.in_chat(p_chat bigint, p_profile bigint)
returns boolean language sql stable security definer
set search_path = pg_catalog, public, pg_temp as $$
  select exists (
    select 1 from pingr_private.chats c
     where c.id = p_chat and (c.a = p_profile or c.b = p_profile)
  );
$$;

-- 5. Settings presets API.
create or replace function pingr_private.settings_list()
returns jsonb language sql stable security definer
set search_path = pg_catalog, public, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id', b.id, 'name', b.name, 'kind', b.kind, 'revision', b.revision,
    'updated_at', b.updated_at) order by b.updated_at desc), '[]'::jsonb)
  from pingr_private.settings_bundles b
  where b.owner_id = pingr_private.current_profile();
$$;

create or replace function pingr_private.settings_get(p_name text)
returns jsonb language sql stable security definer
set search_path = pg_catalog, public, pg_temp as $$
  select coalesce(
    (select jsonb_build_object('id', b.id, 'name', b.name, 'kind', b.kind,
       'revision', b.revision, 'value', b.value, 'updated_at', b.updated_at)
     from pingr_private.settings_bundles b
     where b.owner_id = pingr_private.current_profile() and b.name = p_name),
    'null'::jsonb);
$$;

create or replace function pingr_private.settings_put(p_name text, p_value jsonb, p_kind text default 'custom')
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, pg_temp as $$
declare v_owner bigint; v_row pingr_private.settings_bundles;
begin
  if p_value is null or jsonb_typeof(p_value) <> 'object' then
    raise exception 'settings value must be a json object' using errcode = '22023';
  end if;
  if char_length(btrim(coalesce(p_name, ''))) not between 1 and 64 then
    raise exception 'Имя настройки: от 1 до 64 символов' using errcode = '22023';
  end if;
  v_owner := pingr_private.current_profile();
  if v_owner is null then raise exception 'Войдите в облачный профиль' using errcode = '28000'; end if;
  insert into pingr_private.settings_bundles(owner_id, name, kind, value)
  values (v_owner, btrim(p_name), coalesce(nullif(p_kind, ''), 'custom'), p_value)
  on conflict (owner_id, name) do update
    set value = excluded.value,
        kind = excluded.kind,
        revision = pingr_private.settings_bundles.revision + 1,
        updated_at = now()
  returning * into v_row;
  return jsonb_build_object('id', v_row.id, 'name', v_row.name, 'kind', v_row.kind,
    'revision', v_row.revision, 'value', v_row.value);
end $$;

create or replace function pingr_private.settings_delete(p_name text)
returns boolean language plpgsql security definer
set search_path = pg_catalog, public, pg_temp as $$
declare v_owner bigint; v_kind text;
begin
  v_owner := pingr_private.current_profile();
  if v_owner is null then raise exception 'Войдите в облачный профиль' using errcode = '28000'; end if;
  select kind into v_kind from pingr_private.settings_bundles
   where owner_id = v_owner and name = p_name;
  if v_kind = 'default' then
    raise exception 'Настройку по умолчанию удалить нельзя' using errcode = '22023';
  end if;
  delete from pingr_private.settings_bundles where owner_id = v_owner and name = p_name;
  update pingr_private.profiles
     set active_settings = null
   where id = v_owner
     and active_settings not in (select id from pingr_private.settings_bundles where owner_id = v_owner);
  return true;
end $$;

create or replace function pingr_private.settings_activate(p_name text)
returns bigint language plpgsql security definer
set search_path = pg_catalog, public, pg_temp as $$
declare v_owner bigint; v_id bigint;
begin
  v_owner := pingr_private.current_profile();
  if v_owner is null then raise exception 'Войдите в облачный профиль' using errcode = '28000'; end if;
  select id into v_id from pingr_private.settings_bundles where owner_id = v_owner and name = p_name;
  if v_id is null then raise exception 'Настройка не найдена' using errcode = '22023'; end if;
  update pingr_private.profiles
     set active_settings = v_id, settings_revision = settings_revision + 1
   where id = v_owner;
  return v_id;
end $$;

-- 6. Device registry.
create or replace function pingr_private.device_touch(p_key text, p_platform text default 'unknown', p_label text default '')
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, pg_temp as $$
declare v_owner bigint; v_row pingr_private.devices;
begin
  if char_length(coalesce(p_key, '')) not between 8 and 128 then
    raise exception 'Некорректный ключ устройства' using errcode = '22023';
  end if;
  v_owner := pingr_private.current_profile();
  if v_owner is null then raise exception 'Войдите в облачный профиль' using errcode = '28000'; end if;
  insert into pingr_private.devices(owner_id, device_key, platform, label)
  values (v_owner, p_key, coalesce(nullif(p_platform, ''), 'unknown'), coalesce(p_label, ''))
  on conflict (owner_id, device_key) do update
    set last_seen = now(),
        platform = excluded.platform,
        label = case when excluded.label = '' then pingr_private.devices.label else excluded.label end
  returning * into v_row;
  return jsonb_build_object('id', v_row.id, 'key', v_row.device_key,
    'platform', v_row.platform, 'label', v_row.label, 'last_seen', v_row.last_seen);
end $$;

create or replace function pingr_private.device_list()
returns jsonb language sql stable security definer
set search_path = pg_catalog, public, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', d.id, 'key', d.device_key,
    'platform', d.platform, 'label', d.label, 'last_seen', d.last_seen)
    order by d.last_seen desc), '[]'::jsonb)
  from pingr_private.devices d
  where d.owner_id = pingr_private.current_profile();
$$;

create or replace function pingr_private.device_forget(p_key text)
returns boolean language plpgsql security definer
set search_path = pg_catalog, public, pg_temp as $$
declare v_owner bigint;
begin
  v_owner := pingr_private.current_profile();
  if v_owner is null then raise exception 'Войдите в облачный профиль' using errcode = '28000'; end if;
  delete from pingr_private.devices where owner_id = v_owner and device_key = p_key;
  return true;
end $$;

-- 7. Polls API.
create or replace function pingr_private.poll_create(
  p_chat bigint, p_question text, p_options jsonb,
  p_multiple boolean default false, p_anonymous boolean default false)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, pg_temp as $$
declare v_owner bigint; v_msg bigint; v_opts jsonb; v_poll pingr_private.polls;
begin
  v_owner := pingr_private.current_profile();
  if v_owner is null then raise exception 'Войдите в облачный профиль' using errcode = '28000'; end if;
  if char_length(btrim(coalesce(p_question, ''))) not between 1 and 300 then
    raise exception 'Вопрос должен быть от 1 до 300 символов' using errcode = '22023';
  end if;
  if jsonb_typeof(p_options) <> 'array'
     or jsonb_array_length(p_options) < 2 or jsonb_array_length(p_options) > 10 then
    raise exception 'Нужно от 2 до 10 вариантов' using errcode = '22023';
  end if;
  if exists (select 1 from jsonb_array_elements_text(p_options) o
             where char_length(btrim(o)) < 1 or char_length(o) > 100) then
    raise exception 'Вариант должен быть от 1 до 100 символов' using errcode = '22023';
  end if;
  v_opts := (select jsonb_agg(btrim(o)) from jsonb_array_elements_text(p_options) o);
  if not pingr_private.in_chat(p_chat, v_owner) then
    raise exception 'Нет доступа к чату' using errcode = '42501';
  end if;
  insert into pingr_private.messages(chat_id, sender_id, text, timestamp, nonce)
  values (p_chat, v_owner, '📊 ' || btrim(p_question),
          (extract(epoch from now()) * 1000)::bigint, gen_random_uuid())
  returning id into v_msg;
  insert into pingr_private.polls(chat_id, message_id, author_id, question, options, multiple, anonymous)
  values (p_chat, v_msg, v_owner, btrim(p_question), v_opts, p_multiple, p_anonymous)
  returning * into v_poll;
  return jsonb_build_object('id', v_poll.id, 'message_id', v_msg);
end $$;

create or replace function pingr_private.poll_vote(p_poll bigint, p_option int)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, pg_temp as $$
declare v_owner bigint; v_poll pingr_private.polls;
begin
  v_owner := pingr_private.current_profile();
  if v_owner is null then raise exception 'Войдите в облачный профиль' using errcode = '28000'; end if;
  select * into v_poll from pingr_private.polls where id = p_poll;
  if v_poll.id is null then raise exception 'Опрос не найден' using errcode = '22023'; end if;
  if v_poll.closed then raise exception 'Опрос завершён' using errcode = '22023'; end if;
  if p_option < 0 or p_option >= jsonb_array_length(v_poll.options) then
    raise exception 'Неверный вариант' using errcode = '22023';
  end if;
  if not pingr_private.in_chat(v_poll.chat_id, v_owner) then
    raise exception 'Нет доступа к чату' using errcode = '42501';
  end if;
  if not v_poll.multiple then
    delete from pingr_private.poll_votes where poll_id = p_poll and voter_id = v_owner;
  end if;
  insert into pingr_private.poll_votes(poll_id, voter_id, option_index)
  values (p_poll, v_owner, p_option)
  on conflict do nothing;
  return pingr_private.poll_results(p_poll);
end $$;

create or replace function pingr_private.poll_close(p_poll bigint)
returns jsonb language plpgsql security definer
set search_path = pg_catalog, public, pg_temp as $$
declare v_owner bigint; v_poll pingr_private.polls;
begin
  v_owner := pingr_private.current_profile();
  if v_owner is null then raise exception 'Войдите в облачный профиль' using errcode = '28000'; end if;
  select * into v_poll from pingr_private.polls where id = p_poll;
  if v_poll.id is null then raise exception 'Опрос не найден' using errcode = '22023'; end if;
  if v_poll.author_id <> v_owner then
    raise exception 'Завершить опрос может только автор' using errcode = '42501';
  end if;
  update pingr_private.polls set closed = true where id = p_poll;
  return pingr_private.poll_results(p_poll);
end $$;

create or replace function pingr_private.poll_results(p_poll bigint)
returns jsonb language sql stable security definer
set search_path = pg_catalog, public, pg_temp as $$
  select jsonb_build_object(
    'id', pl.id, 'message_id', pl.message_id, 'chat_id', pl.chat_id,
    'author_id', pl.author_id, 'question', pl.question, 'options', pl.options,
    'multiple', pl.multiple, 'anonymous', pl.anonymous, 'closed', pl.closed,
    'total', (select count(distinct voter_id) from pingr_private.poll_votes v where v.poll_id = pl.id),
    'counts', (select coalesce(jsonb_agg(q.c order by q.idx), '[]'::jsonb) from (
        select i.idx, count(v.voter_id)::int as c
          from generate_series(0, jsonb_array_length(pl.options) - 1) as i(idx)
          left join pingr_private.poll_votes v
            on v.poll_id = pl.id and v.option_index = i.idx
         group by i.idx) q),
    'voters', (select coalesce(jsonb_agg(q.ids order by q.idx), '[]'::jsonb) from (
        select i.idx, coalesce(jsonb_agg(v.voter_id order by v.voter_id), '[]'::jsonb) as ids
          from generate_series(0, jsonb_array_length(pl.options) - 1) as i(idx)
          left join pingr_private.poll_votes v
            on v.poll_id = pl.id and v.option_index = i.idx
         group by i.idx) q),
    'mine', (select coalesce(jsonb_agg(v.option_index order by v.option_index), '[]'::jsonb)
               from pingr_private.poll_votes v
              where v.poll_id = pl.id and v.voter_id = pingr_private.current_profile()))
  from pingr_private.polls pl where pl.id = p_poll;
$$;

create or replace function pingr_private.poll_for_message(p_message bigint)
returns jsonb language sql stable security definer
set search_path = pg_catalog, public, pg_temp as $$
  select pingr_private.poll_results(pl.id)
  from pingr_private.polls pl
  where pl.message_id = p_message
    and pingr_private.in_chat(pl.chat_id, pingr_private.current_profile());
$$;

-- 8. Internal grants.
grant execute on function pingr_private.current_profile() to authenticated;
grant execute on function pingr_private.in_chat(bigint, bigint) to authenticated;
grant execute on function pingr_private.settings_list() to authenticated;
grant execute on function pingr_private.settings_get(text) to authenticated;
grant execute on function pingr_private.settings_put(text, jsonb, text) to authenticated;
grant execute on function pingr_private.settings_delete(text) to authenticated;
grant execute on function pingr_private.settings_activate(text) to authenticated;
grant execute on function pingr_private.device_touch(text, text, text) to authenticated;
grant execute on function pingr_private.device_list() to authenticated;
grant execute on function pingr_private.device_forget(text) to authenticated;
grant execute on function pingr_private.poll_create(bigint, text, jsonb, boolean, boolean) to authenticated;
grant execute on function pingr_private.poll_vote(bigint, int) to authenticated;
grant execute on function pingr_private.poll_close(bigint) to authenticated;
grant execute on function pingr_private.poll_results(bigint) to authenticated;
grant execute on function pingr_private.poll_for_message(bigint) to authenticated;

-- 9. Public wrappers, same shape as the existing pingr_* RPC surface.
create or replace function public.pingr_settings_list() returns jsonb
language sql security definer set search_path = pg_catalog, public, pg_temp
as $$ select pingr_private.settings_list(); $$;

create or replace function public.pingr_settings_get(p_name text) returns jsonb
language sql security definer set search_path = pg_catalog, public, pg_temp
as $$ select pingr_private.settings_get(p_name); $$;

create or replace function public.pingr_settings_put(p_name text, p_value jsonb, p_kind text default 'custom')
returns jsonb language sql security definer set search_path = pg_catalog, public, pg_temp
as $$ select pingr_private.settings_put(p_name, p_value, p_kind); $$;

create or replace function public.pingr_settings_delete(p_name text) returns boolean
language sql security definer set search_path = pg_catalog, public, pg_temp
as $$ select pingr_private.settings_delete(p_name); $$;

create or replace function public.pingr_settings_activate(p_name text) returns bigint
language sql security definer set search_path = pg_catalog, public, pg_temp
as $$ select pingr_private.settings_activate(p_name); $$;

create or replace function public.pingr_device_touch(p_key text, p_platform text default 'unknown', p_label text default '')
returns jsonb language sql security definer set search_path = pg_catalog, public, pg_temp
as $$ select pingr_private.device_touch(p_key, p_platform, p_label); $$;

create or replace function public.pingr_device_list() returns jsonb
language sql security definer set search_path = pg_catalog, public, pg_temp
as $$ select pingr_private.device_list(); $$;

create or replace function public.pingr_device_forget(p_key text) returns boolean
language sql security definer set search_path = pg_catalog, public, pg_temp
as $$ select pingr_private.device_forget(p_key); $$;

create or replace function public.pingr_poll_create(p_chat bigint, p_question text, p_options jsonb,
  p_multiple boolean default false, p_anonymous boolean default false) returns jsonb
language sql security definer set search_path = pg_catalog, public, pg_temp
as $$ select pingr_private.poll_create(p_chat, p_question, p_options, p_multiple, p_anonymous); $$;

create or replace function public.pingr_poll_vote(p_poll bigint, p_option int) returns jsonb
language sql security definer set search_path = pg_catalog, public, pg_temp
as $$ select pingr_private.poll_vote(p_poll, p_option); $$;

create or replace function public.pingr_poll_close(p_poll bigint) returns jsonb
language sql security definer set search_path = pg_catalog, public, pg_temp
as $$ select pingr_private.poll_close(p_poll); $$;

create or replace function public.pingr_poll_results(p_poll bigint) returns jsonb
language sql security definer set search_path = pg_catalog, public, pg_temp
as $$ select pingr_private.poll_results(p_poll); $$;

create or replace function public.pingr_poll_for_message(p_message bigint) returns jsonb
language sql security definer set search_path = pg_catalog, public, pg_temp
as $$ select pingr_private.poll_for_message(p_message); $$;

create or replace function public.pingr_polls_for_messages(p_messages bigint[]) returns jsonb
language sql security definer set search_path = pg_catalog, public, pg_temp
as $$
  select coalesce(jsonb_object_agg(k, v), '{}'::jsonb) from (
    select m::text as k, pingr_private.poll_for_message(m) as v
      from unnest(p_messages) m
     where pingr_private.poll_for_message(m) is not null) q;
$$;

revoke all on function public.pingr_settings_list() from public, anon;
revoke all on function public.pingr_settings_get(text) from public, anon;
revoke all on function public.pingr_settings_put(text, jsonb, text) from public, anon;
revoke all on function public.pingr_settings_delete(text) from public, anon;
revoke all on function public.pingr_settings_activate(text) from public, anon;
revoke all on function public.pingr_device_touch(text, text, text) from public, anon;
revoke all on function public.pingr_device_list() from public, anon;
revoke all on function public.pingr_device_forget(text) from public, anon;
revoke all on function public.pingr_poll_create(bigint, text, jsonb, boolean, boolean) from public, anon;
revoke all on function public.pingr_poll_vote(bigint, int) from public, anon;
revoke all on function public.pingr_poll_close(bigint) from public, anon;
revoke all on function public.pingr_poll_results(bigint) from public, anon;
revoke all on function public.pingr_poll_for_message(bigint) from public, anon;
revoke all on function public.pingr_polls_for_messages(bigint[]) from public, anon;

grant execute on function public.pingr_settings_list() to authenticated;
grant execute on function public.pingr_settings_get(text) to authenticated;
grant execute on function public.pingr_settings_put(text, jsonb, text) to authenticated;
grant execute on function public.pingr_settings_delete(text) to authenticated;
grant execute on function public.pingr_settings_activate(text) to authenticated;
grant execute on function public.pingr_device_touch(text, text, text) to authenticated;
grant execute on function public.pingr_device_list() to authenticated;
grant execute on function public.pingr_device_forget(text) to authenticated;
grant execute on function public.pingr_poll_create(bigint, text, jsonb, boolean, boolean) to authenticated;
grant execute on function public.pingr_poll_vote(bigint, int) to authenticated;
grant execute on function public.pingr_poll_close(bigint) to authenticated;
grant execute on function public.pingr_poll_results(bigint) to authenticated;
grant execute on function public.pingr_poll_for_message(bigint) to authenticated;
grant execute on function public.pingr_polls_for_messages(bigint[]) to authenticated;

notify pgrst, 'reload schema';
commit;

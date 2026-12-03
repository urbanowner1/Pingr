-- Bootstrap: one-time setup to allow applying migrations over PostgREST RPC.
-- Run this ONCE in the Supabase SQL Editor. Afterwards migrations can be applied
-- with the service_role key via POST /rest/v1/rpc/exec_sql { "sql": "..." }.
begin;

create or replace function public.exec_sql(sql text)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_result jsonb;
begin
  execute sql;
  v_result := jsonb_build_object('ok', true);
  return v_result;
end $$;

revoke all on function public.exec_sql(text) from public, anon, authenticated;
grant execute on function public.exec_sql(text) to service_role;

notify pgrst, 'reload schema';
commit;


-- Hotfix after 006. Two defects found by probing the live project:
--
--   1. pingr_send exists twice (5-arg from 002 and 6-arg from 006). PostgREST
--      cannot pick an overload and answers PGRST203. 006 redefines the function
--      but never drops the old signature, so drop it here.
--   2. pingr_private.new_user() does not match the profiles table: it leaves
--      username / display_name null and writes an empty avatar_path, which
--      violates the NOT NULL columns and profiles_avatar_path_check.
--
-- Additive and idempotent: safe to re-run.
begin;

-- 1. Keep only the 006 version of pingr_send.
drop function if exists public.pingr_send(bigint, text, uuid, text, bigint);

-- 2. Align the signup trigger with the profiles table created by 001.
--    Username and display name come from the auth metadata; avatar_path falls
--    back to the preset image used by bot profiles so the CHECK passes.
create or replace function pingr_private.new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_username text;
  v_display text;
  v_avatar text;
begin
  v_username := btrim(coalesce(new.raw_user_meta_data->>'username', ''));
  if v_username = '' then
    v_username := 'user_' || substr(replace(new.id::text, '-', ''), 1, 12);
  end if;

  v_display := btrim(coalesce(new.raw_user_meta_data->>'display_name', ''));
  if v_display = '' then
    v_display := v_username;
  end if;

  v_avatar := coalesce(nullif(btrim(coalesce(new.raw_user_meta_data->>'avatar_path', '')), ''), 'preset/0');

  insert into pingr_private.profiles (auth_id, username, display_name, avatar_path, is_bot)
  values (new.id, v_username, v_display, v_avatar, false)
  on conflict (auth_id) do nothing;

  return new;
end $$;

-- Usernames arrive from user input, so duplicates must not break signup.
do $$ begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'profiles_username_key' and conrelid = 'pingr_private.profiles'::regclass
  ) and not exists (
    select 1 from pg_indexes
    where schemaname = 'pingr_private' and indexname = 'profiles_username_key'
  ) then
    begin
      alter table pingr_private.profiles add constraint profiles_username_key unique (username);
    exception when unique_violation or duplicate_object then null;
    end;
  end if;
end $$;

notify pgrst, 'reload schema';
commit;


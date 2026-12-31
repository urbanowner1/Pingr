-- Source only. Staff label is a separate, operator-controlled visibility
-- designation, never an authorization role. Creates no granted labels.
begin;

create table if not exists pingr_private.staff_label_visibility (
  user_id bigint primary key references pingr_private.profiles(id) on delete cascade,
  auth_id uuid not null unique references pingr_private.admin_readers(auth_id) on delete cascade,
  designated_at timestamptz not null default now()
);
alter table pingr_private.staff_label_visibility enable row level security;
revoke all on table pingr_private.staff_label_visibility from public,anon,authenticated,service_role;

create or replace function pingr_private.staff_label_identity_ok(p_user_id bigint,p_auth_id uuid)
returns boolean language sql stable security definer set search_path='' as $$
  select exists(
    select 1 from pingr_private.profiles p
    join pingr_private.admin_readers ar on ar.auth_id=p.auth_id
    join auth.users u on u.id=ar.auth_id
    where p.id=p_user_id and p.auth_id=p_auth_id
      and u.email_confirmed_at is not null
      and u.deleted_at is null and u.is_anonymous=false
      and (u.banned_until is null or u.banned_until<=now())
  );
$$;

-- Even the operator cannot accidentally designate an ordinary/nonmatching
-- Auth identity; a designation never creates or modifies an allowlist row.
create or replace function pingr_private.staff_label_validate()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  if not pingr_private.staff_label_identity_ok(new.user_id,new.auth_id)
    then raise exception 'staff_label_requires_authorized_profile' using errcode='22023'; end if;
  return new;
end $$;
drop trigger if exists pingr_staff_label_validate on pingr_private.staff_label_visibility;
create trigger pingr_staff_label_validate before insert or update
on pingr_private.staff_label_visibility for each row
execute function pingr_private.staff_label_validate();

-- Never let a stale designation follow a relinked profile. The FK above
-- also clears the designation upon role revocation. Re-granting the role or
-- restoring a profile identity requires an explicit new visibility review.
create or replace function pingr_private.staff_label_on_relink()
returns trigger language plpgsql security definer set search_path='' as $$
begin
  delete from pingr_private.staff_label_visibility where user_id=old.id;
  return new;
end $$;
drop trigger if exists pingr_staff_label_on_relink on pingr_private.profiles;
create trigger pingr_staff_label_on_relink after update of auth_id
on pingr_private.profiles for each row
when (old.auth_id is distinct from new.auth_id)
execute function pingr_private.staff_label_on_relink();

-- Recheck authorization and bound profile identity for every read. Revocation,
-- lost identity binding, deletion, ban or loss of verification removes display
-- without waiting for a cache or an online admin session. SCAM supersedes trust.
create or replace function pingr_private.staff_label_visible(p_user_id bigint)
returns boolean language sql stable security definer set search_path='' as $$
  select exists(
    select 1 from pingr_private.staff_label_visibility s
     where s.user_id=p_user_id
       and pingr_private.staff_label_identity_ok(s.user_id,s.auth_id)
       and not exists(select 1 from pingr_private.account_badges b
         where b.user_id=s.user_id and b.badge='scam')
  );
$$;

revoke all on function pingr_private.staff_label_identity_ok(bigint,uuid),
  pingr_private.staff_label_validate(),
  pingr_private.staff_label_on_relink(),
  pingr_private.staff_label_visible(bigint)
  from public,anon,authenticated,service_role;

-- Preserve existing contact/people/profile scopes and fields, adding just
-- two booleans. Wallet balances, expiry, Auth identity and other admins'
-- membership are not exposed. The profile lookup keeps anonymous suppression.
create or replace function public.pingr_profile_badges(p_user_ids bigint[])
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare data jsonb; actor_id bigint:=pingr_private.actor();
begin
  if p_user_ids is null or cardinality(p_user_ids)>100 or exists(
    select 1 from unnest(p_user_ids) as u(id) where id is null or id<1 or id>9007199254740991)
  then raise exception 'invalid_badge_ids' using errcode='22023'; end if;
  select coalesce(jsonb_agg(jsonb_build_object(
    'user_id',p.id,'badge',coalesce(b.badge,'none'),
    'is_admin_label',pingr_private.staff_label_visible(p.id),
    'premium',coalesce(w.premium_until>now(),false)) order by p.id),'[]'::jsonb)
    into data from pingr_private.profiles p
    left join pingr_private.account_badges b on b.user_id=p.id
    left join pingr_private.wallets w on w.user_id=p.id
    where p.id=any(p_user_ids) and (p.id=actor_id or exists(
      select 1 from pingr_private.chats c where actor_id in(c.a,c.b) and p.id in(c.a,c.b)));
  return data;
end $$;

create or replace function public.pingr_me()
returns jsonb language sql stable security definer set search_path='' as $$
  select to_jsonb(t) from (select p.id,p.username,p.display_name,p.avatar_path,''::text email,
    coalesce(b.badge,'none') badge,
    pingr_private.staff_label_visible(p.id) is_admin_label,
    coalesce(w.premium_until>now(),false) premium
    from pingr_private.profiles p
    left join pingr_private.account_badges b on b.user_id=p.id
    left join pingr_private.wallets w on w.user_id=p.id
    where p.id=pingr_private.actor()) t;
$$;

create or replace function public.pingr_people(p_query text default '')
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_actor bigint:=pingr_private.actor(); v_query text:=lower(btrim(p_query,' @'));
begin
  return coalesce((select jsonb_agg(to_jsonb(t)) from (
    select p.id,p.username,p.display_name,p.avatar_path,p.is_bot,''::text email,
      coalesce(b.badge,'none') badge,
      pingr_private.staff_label_visible(p.id) is_admin_label,
      coalesce(w.premium_until>now(),false) premium
    from pingr_private.profiles p
    left join pingr_private.account_badges b on b.user_id=p.id
    left join pingr_private.wallets w on w.user_id=p.id
    where (v_query='' and (p.id=v_actor or exists(select 1 from pingr_private.chats c
        where v_actor in(c.a,c.b) and p.id in(c.a,c.b))))
      or (char_length(v_query)>=3 and left(p.username,char_length(v_query))=v_query)
    order by p.username limit case when v_query='' then 2147483647 else 50 end
  ) t),'[]'::jsonb);
end $$;

create or replace function public.pingr_public_profile(p_username text)
returns jsonb language sql stable security definer set search_path='' as $$
  select to_jsonb(t) from (
    select p.username,p.display_name,p.avatar_path,p.is_bot,
      case when pingr_private.current_profile() is not null then coalesce(b.badge,'none') else 'none' end badge,
      case when pingr_private.current_profile() is not null then pingr_private.staff_label_visible(p.id) else false end is_admin_label,
      case when pingr_private.current_profile() is not null then coalesce(w.premium_until>now(),false) else false end premium
    from pingr_private.profiles p
    left join pingr_private.account_badges b on b.user_id=p.id
    left join pingr_private.wallets w on w.user_id=p.id
    where p.username=lower(btrim(p_username,' @'))
  ) t;
$$;

-- Existing CREATE OR REPLACE functions retain their exact prior owner/ACL.
notify pgrst,'reload schema';
commit;

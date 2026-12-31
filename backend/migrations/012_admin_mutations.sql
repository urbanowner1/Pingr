-- Pingr Admin actions: source migration only. Requires 011_admin_read_only
-- and the existing profile, wallet and transaction functions. No initial actions.
begin;

create table if not exists pingr_private.account_badges (
  user_id bigint primary key references pingr_private.profiles(id) on delete cascade,
  badge text not null check (badge in ('none','verified','scam')),
  updated_at timestamptz not null default now()
);
create table if not exists pingr_private.admin_actions (
  action_id uuid primary key,
  actor_auth_id uuid not null,
  user_id bigint not null check(user_id>0),
  action text not null,
  amount integer,
  badge text,
  reason text not null check(char_length(reason) between 1 and 240),
  previous_stars bigint not null,
  previous_premium_until timestamptz,
  previous_badge text not null check(previous_badge in ('none','verified','scam')),
  result_stars bigint not null,
  result_premium_until timestamptz,
  result_badge text not null check(result_badge in ('none','verified','scam')),
  created_at timestamptz not null default clock_timestamp(),
  check (
    (action='grant_cubes' and amount is not null and amount between 1 and 10000 and badge is null)
    or (action='extend_premium' and amount is not null and amount between 1 and 365 and badge is null)
    or (action='set_badge' and amount is null and badge is not null and badge in ('none','verified','scam'))
  )
);
-- Intentionally no FKs to users/admins in the audit: account deletion or
-- revoked admin rights must never silently erase prior administrative actions.
create index if not exists pingr_admin_actions_recent on pingr_private.admin_actions(created_at desc,action_id desc);
create index if not exists pingr_admin_actions_target_recent on pingr_private.admin_actions(user_id,created_at desc,action_id desc);
alter table pingr_private.account_badges enable row level security;
alter table pingr_private.admin_actions enable row level security;
revoke all on table pingr_private.account_badges,pingr_private.admin_actions from public,anon,authenticated,service_role;

create or replace function pingr_private.admin_actions_append_only()
returns trigger language plpgsql set search_path='' as $$
begin
  raise exception 'admin_audit_append_only' using errcode='42501';
end $$;
drop trigger if exists pingr_admin_actions_immutable on pingr_private.admin_actions;
create trigger pingr_admin_actions_immutable
before update or delete or truncate on pingr_private.admin_actions
for each statement execute function pingr_private.admin_actions_append_only();
revoke all on function pingr_private.admin_actions_append_only() from public,anon,authenticated,service_role;

-- Positive manual credit, premium extension, or one mutually exclusive badge.
-- The authorized actor is derived only from Supabase auth.uid(), never JSON.
create or replace function public.pingr_admin_apply_action(
  p_action_id uuid,p_user_id bigint,p_action text,p_amount integer,p_badge text,p_reason text
)
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare
  act pingr_private.admin_actions;
  actor_id uuid;
  reason_text text;
  previous_wallet pingr_private.wallets;
  result_wallet pingr_private.wallets;
  old_badge text;
  new_badge text;
  existing_target bigint;
begin
  perform pingr_private.require_admin_reader();
  actor_id:=auth.uid();
  reason_text:=btrim(p_reason);
  if p_action_id is null or p_action_id='00000000-0000-0000-0000-000000000000'::uuid
    or p_user_id is null or p_user_id<1 or p_user_id>9007199254740991
    or p_reason is null or char_length(p_reason)>240 or char_length(reason_text)<1
    or p_reason~'[[:cntrl:]]'
    or p_action is null or p_action not in ('grant_cubes','extend_premium','set_badge')
    or (p_action='grant_cubes' and (p_amount is null or p_amount not between 1 and 10000 or p_badge is not null))
    or (p_action='extend_premium' and (p_amount is null or p_amount not between 1 and 365 or p_badge is not null))
    or (p_action='set_badge' and (p_amount is not null or p_badge is null or p_badge not in ('none','verified','scam')))
  then raise exception 'invalid_admin_action' using errcode='22023'; end if;

  -- Serialize the request identity globally. A repeated action yields its
  -- original recorded result, even if a later action modified the wallet.
  perform pg_advisory_xact_lock(hashtextextended('pingr-admin-action:'||p_action_id::text,0));
  select * into act from pingr_private.admin_actions where action_id=p_action_id;
  if found then
    if act.actor_auth_id<>actor_id or act.user_id<>p_user_id or act.action<>p_action
      or act.amount is distinct from p_amount or act.badge is distinct from p_badge
      or act.reason<>reason_text
    then raise exception 'admin_action_conflict' using errcode='23505'; end if;
    return jsonb_build_object('action_id',act.action_id,'user_id',act.user_id,'action',act.action,
      'replayed',true,'stars',act.result_stars,'premium_until',act.result_premium_until,
      'badge',act.result_badge,'created_at',act.created_at);
  end if;

  -- Keep the target from disappearing, without taking an exclusive profile
  -- lock that could conflict with ordinary payment/ledger foreign-key checks.
  select id into existing_target from pingr_private.profiles where id=p_user_id for key share;
  if not found then raise exception 'admin_target_not_found' using errcode='22023'; end if;
  insert into pingr_private.wallets(user_id) values(p_user_id) on conflict (user_id) do nothing;
  select * into previous_wallet from pingr_private.wallets where user_id=p_user_id for update;
  select coalesce((select badge from pingr_private.account_badges where user_id=p_user_id),'none') into old_badge;
  new_badge:=old_badge;
  -- Recheck after potentially waiting for row locks before writing.
  perform pingr_private.require_admin_reader();

  if p_action='grant_cubes' then
    if exists(select 1 from pingr_private.wallet_transactions
        where user_id=p_user_id and currency='stars' and ref_id='admin:'||p_action_id::text)
    then raise exception 'admin_action_conflict' using errcode='23505'; end if;
    perform pingr_private.wallet_apply(p_user_id,'stars',p_amount::bigint,'admin_grant','admin:'||p_action_id::text);
  elsif p_action='extend_premium' then
    update pingr_private.wallets
       set premium_until=greatest(coalesce(previous_wallet.premium_until,now()),now())+make_interval(days=>p_amount),
           updated_at=now()
     where user_id=p_user_id;
  else
    insert into pingr_private.account_badges(user_id,badge) values(p_user_id,p_badge)
    on conflict (user_id) do update set badge=excluded.badge,updated_at=now();
    new_badge:=p_badge;
  end if;
  select * into result_wallet from pingr_private.wallets where user_id=p_user_id;

  -- The complete immutable outcome and the wallet/badge mutation commit in
  -- the same transaction. No fake payment, no refund, no provider API call.
  insert into pingr_private.admin_actions(action_id,actor_auth_id,user_id,action,amount,badge,reason,
     previous_stars,previous_premium_until,previous_badge,result_stars,result_premium_until,result_badge)
  values(p_action_id,actor_id,p_user_id,p_action,p_amount,p_badge,reason_text,
     previous_wallet.stars,previous_wallet.premium_until,old_badge,result_wallet.stars,result_wallet.premium_until,new_badge)
  returning * into act;
  return jsonb_build_object('action_id',act.action_id,'user_id',act.user_id,'action',act.action,
    'replayed',false,'stars',act.result_stars,'premium_until',act.result_premium_until,
    'badge',act.result_badge,'created_at',act.created_at);
end $$;

create or replace function public.pingr_admin_audit(p_limit integer default 25,p_offset integer default 0,p_user_id bigint default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare data jsonb;
begin
  perform pingr_private.require_admin_reader();
  perform pingr_private.admin_validate_page(p_limit,p_offset,p_user_id);
  select coalesce(jsonb_agg(jsonb_build_object(
      'action_id',t.action_id,'user_id',t.user_id,'username',t.username,
      'actor_ref','admin-'||substr(md5(t.actor_auth_id::text),1,16),
      'action',t.action,'amount',t.amount,'badge',t.badge,'reason',t.reason,
      'stars',t.result_stars,'premium_until',t.result_premium_until,
      'result_badge',t.result_badge,'created_at',t.created_at)
        order by t.created_at desc,t.action_id desc),'[]'::jsonb) into data
    from (select a.*,coalesce(p.username,'#'||a.user_id::text) username
        from pingr_private.admin_actions a left join pingr_private.profiles p on p.id=a.user_id
        where (p_user_id is null or a.user_id=p_user_id)
        order by a.created_at desc,a.action_id desc limit (p_limit+1) offset p_offset) t;
  return pingr_private.admin_pack_page(data,p_limit,p_offset);
end $$;

-- Only self and existing conversation peers can be queried by raw ID.
-- For arbitrary directory search we instead add one badge field to the
-- existing authorized profile/people results below; no new enumeration path.
create or replace function public.pingr_profile_badges(p_user_ids bigint[])
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare data jsonb; actor_id bigint:=pingr_private.actor();
begin
  if p_user_ids is null or cardinality(p_user_ids)>100 or exists(
    select 1 from unnest(p_user_ids) as u(id) where id is null or id<1 or id>9007199254740991)
  then raise exception 'invalid_badge_ids' using errcode='22023'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('user_id',p.id,'badge',coalesce(b.badge,'none')) order by p.id),'[]'::jsonb)
    into data from pingr_private.profiles p
    left join pingr_private.account_badges b on b.user_id=p.id
    where p.id=any(p_user_ids) and (p.id=actor_id or exists(
      select 1 from pingr_private.chats c where actor_id in(c.a,c.b) and p.id in(c.a,c.b)));
  return data;
end $$;

-- Existing access scopes and every prior field are unchanged. Additive only.
create or replace function public.pingr_me()
returns jsonb language sql stable security definer set search_path='' as $$
  select to_jsonb(t) from (select p.id,p.username,p.display_name,p.avatar_path,''::text email,
    coalesce(b.badge,'none') badge
    from pingr_private.profiles p left join pingr_private.account_badges b on b.user_id=p.id
    where p.id=pingr_private.actor()) t;
$$;

create or replace function public.pingr_people(p_query text default '')
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v_actor bigint:=pingr_private.actor(); v_query text:=lower(btrim(p_query,' @'));
begin
  return coalesce((select jsonb_agg(to_jsonb(t)) from (
    select p.id,p.username,p.display_name,p.avatar_path,p.is_bot,''::text email,
      coalesce(b.badge,'none') badge
    from pingr_private.profiles p left join pingr_private.account_badges b on b.user_id=p.id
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
      case when pingr_private.current_profile() is not null then coalesce(b.badge,'none') else 'none' end badge
    from pingr_private.profiles p left join pingr_private.account_badges b on b.user_id=p.id
    where p.username=lower(btrim(p_username,' @'))
  ) t;
$$;

-- Preserve the existing normal 500-cube purchase; read expiry only AFTER
-- wallet_apply has acquired its transaction lock. This prevents a lost
-- extension when an admin grant and a normal premium purchase overlap.
create or replace function public.pingr_premium_buy()
returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare v bigint := pingr_private.actor(); v_until timestamptz;
begin
  perform pingr_private.wallet_apply(v,'stars',-500,'premium_30d',null);
  select greatest(coalesce(w.premium_until,now()),now())+interval '30 days' into v_until
    from pingr_private.wallets w where w.user_id=v for update;
  update pingr_private.wallets set premium_until=v_until,updated_at=now() where user_id=v;
  return jsonb_build_object('ok',true,'premium_until',v_until);
end $$;

create or replace function public.pingr_admin_users(p_search text default '',p_limit integer default 25,p_offset integer default 0)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare data jsonb;
begin
  perform pingr_private.require_admin_reader();
  perform pingr_private.admin_validate_page(p_limit,p_offset,null);
  if p_search is null or char_length(p_search)>64 or p_search~'[[:cntrl:]]'
    then raise exception 'invalid_admin_search' using errcode='22023'; end if;
  -- Literal prefix search: % and _ are ordinary characters, never wildcard/SQL.
  select coalesce(jsonb_agg(jsonb_build_object('id',t.id,'username',t.username,
      'coins',t.coins,'stars',t.stars,'premium',t.premium,
      'premium_until',t.premium_until,'badge',t.badge) order by t.id desc),'[]'::jsonb)
    into data
    from (select p.id,p.username,w.coins,w.stars,w.premium_until,coalesce(b.badge,'none') badge,
          (w.premium_until is not null and w.premium_until>now()) premium
        from pingr_private.profiles p
        left join pingr_private.wallets w on w.user_id=p.id
        left join pingr_private.account_badges b on b.user_id=p.id
        where strpos(lower(p.username),lower(p_search))=1
        order by p.id desc limit (p_limit+1) offset p_offset) t;
  return pingr_private.admin_pack_page(data,p_limit,p_offset);
end $$;

create or replace function public.pingr_admin_ledger(p_limit integer default 25,p_offset integer default 0,p_user_id bigint default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare data jsonb;
begin
  perform pingr_private.require_admin_reader();
  perform pingr_private.admin_validate_page(p_limit,p_offset,p_user_id);
  -- Never return arbitrary ref_id or free-form reason. Only known categories
  -- and internal numeric payment references are exposed; no provider payload.
  select coalesce(jsonb_agg(jsonb_build_object('id',t.id,'user_id',t.user_id,'username',t.username,
      'currency',case when t.currency in ('coins','stars') then t.currency else 'other' end,
      'delta',t.delta,
      'reason',case
        when t.reason in ('ping','first_ping_day','topup','gift_in','gift_out','premium_30d','admin_grant') then t.reason
        when t.reason like 'buy:%' then 'buy'
        when t.reason like 'refund:%' then 'refund'
        else 'other' end,
      'reference',case
        when t.reason='topup' and t.ref_id~'^pay:[0-9]{1,19}$' then t.ref_id
        when t.reason~'^refund:[0-9]{1,19}$' then t.reason
        when t.reason='admin_grant' and t.ref_id~'^admin:[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then t.ref_id
        else null end,
      'created_at',t.created_at) order by t.id desc),'[]'::jsonb)
    into data
    from (select l.id,l.user_id,p.username,l.currency,l.delta,l.reason,l.ref_id,l.created_at
        from pingr_private.wallet_transactions l join pingr_private.profiles p on p.id=l.user_id
        where (p_user_id is null or l.user_id=p_user_id)
        order by l.id desc limit (p_limit+1) offset p_offset) t;
  return pingr_private.admin_pack_page(data,p_limit,p_offset);
end $$;


-- Keep RPC privileges behind Auth; the allowlist + AAL2 guard is checked
-- inside every administrative function. No role grants or mutations of data.
revoke all on function public.pingr_admin_apply_action(uuid,bigint,text,integer,text,text),
  public.pingr_admin_audit(integer,integer,bigint),
  public.pingr_profile_badges(bigint[])
  from public,anon,authenticated,service_role;
grant execute on function public.pingr_admin_apply_action(uuid,bigint,text,integer,text,text),
  public.pingr_admin_audit(integer,integer,bigint),
  public.pingr_profile_badges(bigint[])
  to authenticated;
notify pgrst,'reload schema';
commit;

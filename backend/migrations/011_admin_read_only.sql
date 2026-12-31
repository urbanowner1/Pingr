-- Source only, deliberately no initial admin accounts. Requires the Pingr
-- private profile/wallet/payment/ledger tables and Supabase Auth.
begin;

create table if not exists pingr_private.admin_readers (
  auth_id uuid primary key references auth.users(id) on delete cascade,
  granted_at timestamptz not null default now()
);
alter table pingr_private.admin_readers enable row level security;
revoke all on table pingr_private.admin_readers from public, anon, authenticated, service_role;
-- No client policy. Only the database operator may provision/revoke membership.
-- No RPC, token metadata, shared password, or client checkbox can grant membership.

-- Shared check is inaccessible from client RPC. The public precheck below
-- deliberately returns *only* a boolean about the authenticated caller.
create or replace function pingr_private.admin_reader_session_ok(p_require_aal2 boolean)
returns boolean language plpgsql stable security definer set search_path=''
as $$
declare uid uuid := auth.uid();
        claims jsonb := auth.jwt();
        sid text := claims->>'session_id';
begin
  if p_require_aal2 is null or uid is null
      or claims->>'role' is distinct from 'authenticated'
      or coalesce(claims->>'aal','') not in ('aal1','aal2')
      or (p_require_aal2 and claims->>'aal' is distinct from 'aal2')
      or sid is null or sid !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$' then
    return false;
  end if;
  return exists (
    select 1
      from pingr_private.admin_readers ar
      join auth.users u on u.id=ar.auth_id
      join auth.sessions s on s.user_id=u.id and s.id=sid::uuid
     where ar.auth_id=uid
       and u.email_confirmed_at is not null
       and u.deleted_at is null
       and u.is_anonymous=false
       and (u.banned_until is null or u.banned_until<=now())
       and (not p_require_aal2 or s.aal::text='aal2')
       and (s.not_after is null or s.not_after>now())
  );
end $$;

create or replace function pingr_private.require_admin_reader()
returns void language plpgsql stable security definer set search_path=''
as $$
begin
  -- PostgREST validates the JWT. Recheck verified email, allowlist and BOTH
  -- JWT and session AAL2 on every data request. Ignore editable metadata.
  if not pingr_private.admin_reader_session_ok(true) then
    raise exception 'admin_access_denied' using errcode='42501';
  end if;
end $$;

create or replace function public.pingr_admin_can_enroll()
returns boolean language sql stable security definer set search_path=''
as $$ select pingr_private.admin_reader_session_ok(false); $$;

create or replace function pingr_private.admin_validate_page(p_limit integer,p_offset integer,p_user_id bigint)
returns void language plpgsql immutable set search_path='' as $$
begin
  if p_limit is null or p_limit not between 1 and 100
    or p_offset is null or p_offset not between 0 and 10000
    or (p_user_id is not null and p_user_id<1)
  then raise exception 'invalid_admin_page' using errcode='22023'; end if;
end $$;

create or replace function pingr_private.admin_pack_page(p_items jsonb,p_limit integer,p_offset integer)
returns jsonb language sql immutable set search_path='' as $$
select jsonb_build_object(
  'items',case when jsonb_array_length(p_items)>p_limit then p_items-p_limit else p_items end,
  'has_more', jsonb_array_length(p_items)>p_limit and p_offset+p_limit<=10000,
  'next_offset', case when jsonb_array_length(p_items)>p_limit and p_offset+p_limit<=10000 then p_offset+p_limit else null end
);
$$;

create or replace function public.pingr_admin_dashboard()
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare data jsonb;
begin
  perform pingr_private.require_admin_reader();
  select jsonb_build_object(
    'users_total',(select count(*) from pingr_private.profiles),
    'wallets_total',w.n,
    'stars_total',w.stars,
    'coins_total',w.coins,
    'payments_total',p.n,
    'payments_confirmed',p.confirmed,
    'payments_pending',p.waiting,
    'payments_review',p.review,
    'confirmed_amount_rub',p.amount_rub,
    'ledger_entries_total',(select count(*) from pingr_private.wallet_transactions)
  ) into data
  from (select count(*) n,coalesce(sum(stars),0) stars,coalesce(sum(coins),0) coins from pingr_private.wallets) w
  cross join (
    select count(*) n, count(*) filter(where status='succeeded') confirmed,
      count(*) filter(where status in ('pending','waiting')) waiting,
      count(*) filter(where status='review') review,
      coalesce(sum(amount_rub) filter(where status='succeeded'),0) amount_rub
    from pingr_private.payments
  ) p;
  return data;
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
      'coins',t.coins,'stars',t.stars,'premium',t.premium) order by t.id desc),'[]'::jsonb)
    into data
    from (select p.id,p.username,w.coins,w.stars,
          (w.premium_until is not null and w.premium_until>now()) premium
        from pingr_private.profiles p
        left join pingr_private.wallets w on w.user_id=p.id
        where strpos(lower(p.username),lower(p_search))=1
        order by p.id desc limit (p_limit+1) offset p_offset) t;
  return pingr_private.admin_pack_page(data,p_limit,p_offset);
end $$;

create or replace function public.pingr_admin_payments(p_limit integer default 25,p_offset integer default 0,p_user_id bigint default null)
returns jsonb language plpgsql stable security definer set search_path='' as $$
declare data jsonb;
begin
  perform pingr_private.require_admin_reader();
  perform pingr_private.admin_validate_page(p_limit,p_offset,p_user_id);
  select coalesce(jsonb_agg(jsonb_build_object('id',t.id,'user_id',t.user_id,'username',t.username,
      'provider',t.provider,'pack_id',case when t.pack_id~'^[a-zA-Z0-9_-]{1,80}$' then t.pack_id else null end,
      'stars',t.stars,'amount_rub',t.amount_rub,'status',t.status,
      'created_at',t.created_at,'paid_at',t.paid_at) order by t.id desc),'[]'::jsonb)
    into data
    from (select a.id,a.user_id,p.username,a.provider,a.pack_id,a.stars,a.amount_rub,a.status,a.created_at,a.paid_at
        from pingr_private.payments a join pingr_private.profiles p on p.id=a.user_id
        where (p_user_id is null or a.user_id=p_user_id)
        order by a.id desc limit (p_limit+1) offset p_offset) t;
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
        when t.reason in ('ping','first_ping_day','topup','gift_in','gift_out','premium_30d') then t.reason
        when t.reason like 'buy:%' then 'buy'
        when t.reason like 'refund:%' then 'refund'
        else 'other' end,
      'reference',case
        when t.reason='topup' and t.ref_id~'^pay:[0-9]{1,19}$' then t.ref_id
        when t.reason~'^refund:[0-9]{1,19}$' then t.reason
        else null end,
      'created_at',t.created_at) order by t.id desc),'[]'::jsonb)
    into data
    from (select l.id,l.user_id,p.username,l.currency,l.delta,l.reason,l.ref_id,l.created_at
        from pingr_private.wallet_transactions l join pingr_private.profiles p on p.id=l.user_id
        where (p_user_id is null or l.user_id=p_user_id)
        order by l.id desc limit (p_limit+1) offset p_offset) t;
  return pingr_private.admin_pack_page(data,p_limit,p_offset);
end $$;

revoke all on function pingr_private.admin_reader_session_ok(boolean),
  pingr_private.require_admin_reader(),
  pingr_private.admin_validate_page(integer,integer,bigint),
  pingr_private.admin_pack_page(jsonb,integer,integer)
  from public,anon,authenticated,service_role;
revoke all on function public.pingr_admin_can_enroll(),
  public.pingr_admin_dashboard(),
  public.pingr_admin_users(text,integer,integer),
  public.pingr_admin_payments(integer,integer,bigint),
  public.pingr_admin_ledger(integer,integer,bigint)
  from public,anon,authenticated,service_role;
grant execute on function public.pingr_admin_can_enroll(),
  public.pingr_admin_dashboard(),
  public.pingr_admin_users(text,integer,integer),
  public.pingr_admin_payments(integer,integer,bigint),
  public.pingr_admin_ledger(integer,integer,bigint) to authenticated;
notify pgrst,'reload schema';
commit;

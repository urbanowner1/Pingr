-- Targets the already deployed Pingr wallet schema (not present in repo migrations 001..008).
-- Transactional, repeatable; errors roll back the entire migration. Never deletes historical rows.
begin;
set local lock_timeout = '5s';

alter table pingr_private.payments add column if not exists platega_payload uuid;
alter table pingr_private.payments alter column pack_id drop not null;
alter table pingr_private.payments drop constraint if exists payments_provider_check;
alter table pingr_private.payments add constraint payments_provider_check check (provider in ('yookassa','platega'));
alter table pingr_private.payments drop constraint if exists payments_status_check;
alter table pingr_private.payments add constraint payments_status_check check (status in ('pending','waiting','succeeded','canceled','failed','refunded','review'));
alter table pingr_private.payments drop constraint if exists payments_platega_source_check;
alter table pingr_private.payments add constraint payments_platega_source_check check (
  (provider='platega' and platega_payload is not null and amount_rub between 1 and 10000 and (pack_id is not null or (amount_rub=trunc(amount_rub) and stars=amount_rub)))
  or (provider='yookassa' and platega_payload is null and pack_id is not null));
create unique index if not exists pingr_payments_platega_payload on pingr_private.payments(platega_payload) where platega_payload is not null;

-- Legacy creation/confirmation/refund shortcuts are not callable from an app or a retired Edge.
-- Keep definitions and historical rows. The new flow uses none of these old RPCs.
revoke all on function public.pingr_stars_create_payment(text),
  public.pingr_stars_confirm(bigint,text,jsonb), public.pingr_stars_revoke(bigint)
  from public, anon, authenticated, service_role;
revoke all on function pingr_private.wallet_apply(bigint,text,bigint,text,text) from public, anon, authenticated;

-- Keep the old cancel operation for historic YooKassa rows only. A Platega order is
-- never made final by customer/browser input.
create or replace function public.pingr_payment_cancel(p_payment bigint)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare v bigint := pingr_private.actor();
begin
  update pingr_private.payments set status='canceled'
    where id=p_payment and user_id=v and provider='yookassa' and status in ('pending','waiting');
  if not found then raise exception 'Платёж нельзя отменить'; end if;
  return jsonb_build_object('ok',true);
end $$;

-- The Edge obtains p_auth only from GoTrue /auth/v1/user (not from JSON or decoded JWT claims).
create or replace function public.pingr_platega_reserve(p_auth uuid,p_pack text,p_amount integer)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v bigint; cost numeric; n bigint; o pingr_private.payments;
begin
  select id into v from pingr_private.profiles where auth_id=p_auth;
  if v is null then raise exception 'profile_required'; end if;
  if (p_pack is null)=(p_amount is null) then raise exception 'invalid_order'; end if;
  if p_pack is not null then
    select price_rub, stars+bonus_stars into cost,n from pingr_private.star_packs where id=p_pack and active;
    if not found then raise exception 'pack_unavailable'; end if;
  else cost:=p_amount; n:=p_amount;
  end if;
  if cost not between 1 and 10000 or cost<>round(cost,2) or n<=0 then raise exception 'invalid_order'; end if;
  -- Serialize checkout requests per profile, including concurrent double-clicks.
  perform pg_advisory_xact_lock(v);
  select * into o from pingr_private.payments where user_id=v and provider='platega'
    and pack_id is not distinct from p_pack and amount_rub=cost and stars=n
    and status in ('pending','waiting') and created_at > now()-interval '2 minutes'
    order by created_at desc, id desc limit 1;
  if found then
    if o.confirmation_url is null then raise exception 'checkout_in_progress'; end if;
    return jsonb_build_object('fresh',false,'payment_id',o.id,'checkout_url',o.confirmation_url,'stars',o.stars,'amount_rub',o.amount_rub);
  end if;
  if (select count(*) from pingr_private.payments where user_id=v and provider='platega' and created_at>now()-interval '5 minutes') >= 5 then
    raise exception 'too_many_orders';
  end if;
  insert into pingr_private.payments(user_id,pack_id,amount_rub,stars,status,provider,platega_payload)
    values (v,p_pack,cost,n,'pending','platega',gen_random_uuid()) returning * into o;
  return jsonb_build_object('fresh',true,'payment_id',o.id,'payload',o.platega_payload,'stars',o.stars,'amount_rub',o.amount_rub);
end $$;

create or replace function public.pingr_platega_attach(p_id bigint,p_payload uuid,p_tx uuid,p_url text)
returns boolean language plpgsql security definer set search_path='' as $$
begin
  if p_tx is null or p_url is null or length(p_url)>4096 or p_url !~ '^https://' then raise exception 'invalid_binding'; end if;
  update pingr_private.payments set provider_payment_id=p_tx::text,confirmation_url=p_url,status='waiting'
    where id=p_id and provider='platega' and platega_payload=p_payload and provider_payment_id is null and status='pending';
  if not found then raise exception 'order_conflict'; end if;
  return true;
end $$;

-- Called after BOTH credential headers matched. Require the exact stored transaction AND payload.
create or replace function public.pingr_platega_lookup(p_tx uuid,p_payload uuid)
returns jsonb language sql stable security definer set search_path='' as $$
  select jsonb_build_object('payment_id',id,'amount_rub',amount_rub,'payload',platega_payload,'status',status)
    from pingr_private.payments where provider='platega' and provider_payment_id=p_tx::text and platega_payload=p_payload;
$$;

-- Server-only. Canonical verification happens in the Edge before this transaction.
-- Credit, wallet ledger entry and order state are committed together or not at all.
create or replace function public.pingr_platega_settle(p_id bigint,p_tx uuid,p_payload uuid,p_expected numeric,p_state text)
returns text language plpgsql security definer set search_path='' as $$
declare o pingr_private.payments;
begin
  select * into o from pingr_private.payments where id=p_id and provider='platega' and provider_payment_id=p_tx::text and platega_payload=p_payload for update;
  if not found or p_expected is null or o.amount_rub<>p_expected then raise exception 'order_conflict'; end if;
  if p_state='REVIEW' then
    update pingr_private.payments set status='review' where id=o.id and status not in ('refunded','review');
  elsif p_state='CONFIRMED' then
    if o.paid_at is null and o.status in ('pending','waiting','canceled') then
      perform pingr_private.wallet_apply(o.user_id,'stars',o.stars,'topup','pay:'||o.id::text);
      update pingr_private.payments set status='succeeded',paid_at=now() where id=o.id;
    end if;
  elsif p_state='CANCELED' then
    update pingr_private.payments set status='canceled' where id=o.id and status in ('pending','waiting');
  elsif p_state is distinct from 'PENDING' then raise exception 'invalid_state';
  end if;
  return (select status from pingr_private.payments where id=o.id);
end $$;

revoke all on function public.pingr_platega_reserve(uuid,text,integer),public.pingr_platega_attach(bigint,uuid,uuid,text),
  public.pingr_platega_lookup(uuid,uuid),public.pingr_platega_settle(bigint,uuid,uuid,numeric,text) from public,anon,authenticated;
grant execute on function public.pingr_platega_reserve(uuid,text,integer),public.pingr_platega_attach(bigint,uuid,uuid,text),
  public.pingr_platega_lookup(uuid,uuid),public.pingr_platega_settle(bigint,uuid,uuid,numeric,text) to service_role;
notify pgrst,'reload schema';
commit;

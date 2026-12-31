-- Keep the wallet read genuinely STABLE. Wallets are created by the profiles
-- INSERT trigger (pingr_private.new_wallet) and the existing wallet_apply path.
-- A previously deployed STABLE function tried to INSERT even on a conflict,
-- making the balance read fail while a correctly paid order was visible.
begin;

create or replace function public.pingr_wallet()
returns jsonb
language plpgsql
stable security definer
set search_path = ''
as $$
declare v bigint := pingr_private.actor(); w pingr_private.wallets;
begin
  select * into w from pingr_private.wallets where user_id = v;
  if not found then raise exception 'Кошелёк не инициализирован'; end if;
  return jsonb_build_object(
    'user_id', v,
    'coins', w.coins,
    'stars', w.stars,
    'premium', (w.premium_until is not null and w.premium_until > now()),
    'premium_until', w.premium_until,
    'updated_at', w.updated_at);
end $$;

-- CREATE OR REPLACE preserves the existing function ownership and ACL.
notify pgrst, 'reload schema';
commit;

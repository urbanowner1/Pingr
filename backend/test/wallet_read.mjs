// Offline regression for a pre-existing, independent Pingr wallet-read bug.
import {PGlite} from '@electric-sql/pglite';
import {readFile} from 'node:fs/promises';
import {test,after} from 'node:test';
import assert from 'node:assert/strict';
const pg = new PGlite();after(()=>pg.close());
await pg.exec(`
create role anon;
create role authenticated;
create schema pingr_private;
create table pingr_private.profiles(id bigint primary key);
create table pingr_private.wallets(user_id bigint primary key references pingr_private.profiles(id), coins bigint not null default 0, stars bigint not null default 0, premium_until timestamptz, updated_at timestamptz not null default now());
create function pingr_private.actor() returns bigint language plpgsql stable security definer set search_path='' as $$
declare v bigint;
begin
  select id into v from pingr_private.profiles where id= nullif(current_setting('pingr.test_actor',true),'')::bigint;
  if v is null then raise exception 'Войдите в облачный профиль' using errcode='42501';end if;
  return v;
end $$;
create function pingr_private.new_wallet() returns trigger language plpgsql security definer set search_path='' as $$
begin
  insert into pingr_private.wallets(user_id,coins,stars) values(new.id,0,0) on conflict (user_id) do nothing;
  return new;
end $$;
create trigger pingr_new_wallet after insert on pingr_private.profiles for each row execute function pingr_private.new_wallet();
create function public.pingr_wallet() returns jsonb language plpgsql stable security definer set search_path='' as $$
declare v bigint := pingr_private.actor(); w pingr_private.wallets;
begin
  insert into pingr_private.wallets(user_id) values(v) on conflict (user_id) do nothing;
  select * into w from pingr_private.wallets where user_id=v;
  return jsonb_build_object('user_id',v,'coins',w.coins,'stars',w.stars,'premium',(w.premium_until is not null and w.premium_until>now()),'premium_until',w.premium_until,'updated_at',w.updated_at);
end $$;
revoke all on function public.pingr_wallet() from public,anon;
grant execute on function public.pingr_wallet() to authenticated;
insert into pingr_private.profiles values(101),(102);
update pingr_private.wallets set coins=17, stars=1 where user_id=101;
select set_config('pingr.test_actor', '101', false);
`);
const migration=await readFile(new URL('../migrations/010_wallet_read.sql',import.meta.url),'utf8');
const read=async q=>(await pg.query(q)).rows[0].v;
test('historical STABLE+INSERT fails for an already existing wallet',async()=>{
  await assert.rejects(()=>read('select public.pingr_wallet() v'),/INSERT is not allowed in a non-volatile function/);
});
test('migration twice preserves definer privileges, genuine STABLE read-only contract and existing paid balance',async()=>{
  const acl=await read("select proacl::text v from pg_proc where oid='public.pingr_wallet()'::regprocedure");
  await pg.exec(migration);await pg.exec(migration);
  assert.equal(await read("select proacl::text v from pg_proc where oid='public.pingr_wallet()'::regprocedure"),acl);
  assert.equal(await read("select provolatile='s' and prosecdef v from pg_proc where oid='public.pingr_wallet()'::regprocedure"),true);
  await pg.exec('set role authenticated;begin read only;');
  const before=await read('select public.pingr_wallet() v');
  assert.equal(before.user_id,101);assert.equal(before.coins,17);assert.equal(before.stars,1);
  assert.deepEqual(Object.keys(before).sort(),['coins','premium','premium_until','stars','updated_at','user_id']);
  assert.deepEqual(await read('select public.pingr_wallet() v'),before);
  await pg.exec("select set_config('pingr.test_actor','102',false)");
  const second=await read('select public.pingr_wallet() v');
  assert.equal(second.user_id,102);assert.equal(second.stars,0);
  await pg.exec('commit;');
  await pg.exec("select set_config('pingr.test_actor','',false)");
  await assert.rejects(()=>read('select public.pingr_wallet() v'),/Войдите в облачный профиль/);
  await pg.exec('reset role;');
  assert.equal(await read('select count(*)::int v from pingr_private.wallets'),2);
  assert.equal(await read("select stars::int v from pingr_private.wallets where user_id=101"),1);
});

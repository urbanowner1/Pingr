// Offline-only synthetic tests. Never use these fixture roles/claims in production.
import {PGlite} from '@electric-sql/pglite';
import {test,after} from 'node:test';
import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';
const pg=new PGlite();after(()=>pg.close());
const src=p=>readFile(new URL(p,import.meta.url),'utf8');
await pg.exec(await src('./fixtures/wallet_platega.sql'));
const uid=n=>'00000000-0000-4000-8000-'+String(n).padStart(12,'0');
const sid=n=>'20000000-0000-4000-8000-'+String(n).padStart(12,'0');
const reqid=n=>'30000000-0000-4000-8000-'+String(n).padStart(12,'0');
await pg.exec(`
alter table pingr_private.profiles add column username text;
alter table pingr_private.profiles add column display_name text;
alter table pingr_private.profiles add column avatar_path text;
alter table pingr_private.profiles add column is_bot boolean default false not null;
update pingr_private.profiles set username=case when id=7 then 'first' else 'second' end,display_name='Test',avatar_path='preset/0';
insert into pingr_private.profiles(id,auth_id,username,display_name,avatar_path) values(9,'00000000-0000-4000-8000-000000000009','third','Test','preset/0');
create table pingr_private.chats(a bigint not null,b bigint not null);
insert into pingr_private.chats values(7,8);
alter table pingr_private.wallets add column coins bigint not null default 0;
alter table pingr_private.wallets add column premium_until timestamptz;
alter table pingr_private.wallets add column updated_at timestamptz not null default now();
alter table pingr_private.wallet_transactions add column created_at timestamptz not null default now();
insert into pingr_private.wallets(user_id,stars,coins,premium_until) values(7,600,17,now()+interval '5 days'),(8,0,0,now()-interval '2 days'),(9,0,0,null);
create schema auth;
create table auth.users(id uuid primary key,email_confirmed_at timestamptz,deleted_at timestamptz,banned_until timestamptz,is_anonymous boolean not null default false);
create table auth.sessions(id uuid primary key,user_id uuid not null references auth.users(id),aal text,not_after timestamptz);
create function auth.jwt() returns jsonb language sql stable as $$
 select coalesce(nullif(current_setting('pingr.fixture.claims',true),'')::jsonb,'{}'::jsonb) $$;
create function auth.uid() returns uuid language sql stable as $$ select (auth.jwt()->>'sub')::uuid $$;
create or replace function pingr_private.actor() returns bigint language plpgsql stable security definer set search_path='' as $$
declare v bigint;begin
 select id into v from pingr_private.profiles where auth_id=auth.uid();
 if v is null then raise exception 'Войдите в облачный профиль' using errcode='42501';end if;return v;end $$;
create function pingr_private.current_profile() returns bigint language sql stable security definer set search_path='' as $$
 select id from pingr_private.profiles where auth_id=auth.uid() $$;
create or replace function pingr_private.wallet_apply(p_user bigint,p_currency text,p_delta bigint,p_reason text,p_ref text)
returns bigint language plpgsql security definer set search_path='' as $$
declare w pingr_private.wallets;v_new bigint;
begin
 if p_delta=0 or p_currency not in ('coins','stars') then raise exception 'invalid movement';end if;
 insert into pingr_private.wallets(user_id) values(p_user) on conflict do nothing;
 select * into w from pingr_private.wallets where user_id=p_user for update;
 if p_ref is not null and exists(select from pingr_private.wallet_transactions where user_id=p_user and currency=p_currency and ref_id=p_ref) then return case when p_currency='coins' then w.coins else w.stars end;end if;
 v_new:=(case when p_currency='coins' then w.coins else w.stars end)+p_delta;
 if v_new<0 then raise exception 'insufficient funds' using errcode='22003';end if;
 update pingr_private.wallets set coins=case when p_currency='coins' then v_new else coins end,stars=case when p_currency='stars' then v_new else stars end,updated_at=now() where user_id=p_user;
 insert into pingr_private.wallet_transactions(user_id,currency,delta,reason,ref_id) values(p_user,p_currency,p_delta,p_reason,p_ref);
 return v_new;end $$;
create function public.pingr_me() returns jsonb language sql stable security definer as $$select '{}'::jsonb$$;
create function public.pingr_people(p_query text default '') returns jsonb language sql stable security definer as $$select '[]'::jsonb$$;
create function public.pingr_public_profile(p_username text) returns jsonb language sql stable security definer as $$select '{}'::jsonb$$;
create function public.pingr_premium_buy() returns jsonb language sql volatile security definer as $$select '{}'::jsonb$$;
`);
for(let n of [1,2,7,8,9]){
 await pg.query('insert into auth.users(id,email_confirmed_at) values($1,now())',[uid(n)]);
 await pg.query('insert into auth.sessions(id,user_id,aal) values($1,$2,$3)',[sid(n),uid(n),n===2?'aal1':'aal2']);
}
await pg.exec(await src('../migrations/009_platega.sql'));
await pg.exec(await src('../migrations/011_admin_read_only.sql'));
for(const n of [1,2,8])await pg.query('insert into pingr_private.admin_readers(auth_id) values($1)',[uid(n)]);
const scalar=async(q,args=[])=>(await pg.query(q,args)).rows[0].v;
const aclNames=['pingr_me()','pingr_people(text)','pingr_public_profile(text)','pingr_premium_buy()','pingr_admin_users(text,integer,integer)','pingr_admin_ledger(integer,integer,bigint)','pingr_platega_settle(bigint,uuid,uuid,numeric,text)'];
const acl=async name=>scalar("select proacl::text v from pg_proc where oid=('public.'||$1)::regprocedure",[name]);
const originalAcl=await Promise.all(aclNames.map(acl));
const migration=await src('../migrations/012_admin_mutations.sql');
await pg.exec(migration);await pg.exec(migration);
async function asUser(n,aal='aal2',role='authenticated'){
 await pg.exec('reset role');
 await pg.query("select set_config('pingr.fixture.claims',$1,false)",[JSON.stringify(n?{sub:uid(n),role:'authenticated',aal,session_id:sid(n)}:{})]);
 await pg.exec('set role '+role);
}
const action=(n,target,kind,amount,badge,reason='test reason')=>scalar('select public.pingr_admin_apply_action($1,$2,$3,$4,$5,$6) v',[reqid(n),target,kind,amount,badge,reason]);
const audits=(limit=25,off=0,target=null)=>scalar('select public.pingr_admin_audit($1,$2,$3) v',[limit,off,target]);
const badges=ids=>scalar('select public.pingr_profile_badges($1::bigint[]) v',[ids]);
async function admin(){await asUser(1);}
async function owner(){await pg.exec('reset role');}
const wallet=target=>scalar('select stars::int v from pingr_private.wallets where user_id=$1',[target]);
const count=table=>scalar('select count(*)::int v from pingr_private.'+table);
test('migration reruns safely, old privileges preserved; no direct badge/audit rights or role self-grant',async()=>{
 assert.deepEqual(await Promise.all(aclNames.map(acl)),originalAcl);
 for(const role of ['anon','authenticated','service_role']){
  for(const tbl of ['admin_actions','account_badges','admin_readers'])
   for(const priv of ['SELECT','INSERT','UPDATE','DELETE','TRUNCATE'])assert.equal(await scalar("select has_table_privilege($1,'pingr_private.'||$2,$3) v",[role,tbl,priv]),false);
  for(const fn of ['pingr_admin_apply_action(uuid,bigint,text,integer,text,text)','pingr_admin_audit(integer,integer,bigint)','pingr_profile_badges(bigint[])'])
   assert.equal(await scalar("select has_function_privilege($1,'public.'||$2,'EXECUTE') v",[role,fn]),role==='authenticated');
 }
 assert.equal(await count('admin_actions'),0);
 assert.equal(await count('account_badges'),0);
});
test('non-admin AAL2 and admin AAL1 denied; invalid actions and missing targets do not mutate',async()=>{
 for(const [n,aal] of [[7,'aal2'],[2,'aal1'],[2,'aal2']]){
  await asUser(n,aal);
  await assert.rejects(()=>action(1,7,'grant_cubes',1,null),e=>e.code==='42501');
  await assert.rejects(()=>audits(),e=>e.code==='42501');
 }
 await admin();
 for(const [n,target,kind,amount,badge,reason] of [
  [1,7,'grant_cubes',0,null,'test'],[2,7,'grant_cubes',10001,null,'test'],[3,7,'grant_cubes',-1,null,'test'],
  [4,7,'extend_premium',366,null,'test'],[5,7,'extend_premium',0,null,'test'],[6,7,'set_badge',2,'verified','test'],
  [7,7,'set_badge',null,'both','test'],[8,7,'grant_cubes',1,'verified','test'],[9,7,'grant_cubes',1,null,'  '],
  [10,7,'grant_cubes',1,null,'x'.repeat(241)],[11,7,'grant_cubes',1,null,'bad\nreason'],[12,999,'grant_cubes',1,null,'test'],
  [13,7,'other',1,null,'test'],[14,7,'extend_premium',null,null,'test']
 ])await assert.rejects(()=>action(n,target,kind,amount,badge,reason),e=>e.code==='22023');
 await owner();assert.equal(await wallet(7),600);assert.equal(await count('admin_actions'),0);assert.equal(await count('wallet_transactions'),0);
});
test('positive manual credit is separate from payment, duplicate UUID exactly-once and mismatched replay denied',async()=>{
 await admin();let result=await action(20,7,'grant_cubes',1,null,'credit fixture');
 assert.equal(result.stars,601);assert.equal(result.replayed,false);
 await action(21,7,'grant_cubes',2,null);
 const replay=await action(20,7,'grant_cubes',1,null,'credit fixture');
 assert.equal(replay.replayed,true);assert.equal(replay.stars,601);
 await assert.rejects(()=>action(20,7,'grant_cubes',2,null,'credit fixture'),e=>e.code==='23505');
 await asUser(8);await assert.rejects(()=>action(20,7,'grant_cubes',1,null,'credit fixture'),e=>e.code==='23505');
 await owner();assert.equal(await wallet(7),603);assert.equal(await count('admin_actions'),2);assert.equal(await count('payments'),1);
 assert.equal(await scalar("select count(*)::int v from pingr_private.wallet_transactions where reason='admin_grant' and ref_id=$1",['admin:'+reqid(20)]),1);
});
test('premium extends future expiry or now for expired wallets, duplicate never doubles; normal premium purchase unchanged',async()=>{
 await owner();const expiry=Date.parse(await scalar('select premium_until::text v from pingr_private.wallets where user_id=7'));
 await admin();const premium=await action(30,7,'extend_premium',10,null);
 assert.equal(Date.parse(premium.premium_until),expiry+10*86400000);
 assert.equal((await action(30,7,'extend_premium',10,null)).premium_until,premium.premium_until);
 const expired=await action(31,8,'extend_premium',2,null);
 assert.ok(Math.abs(Date.parse(expired.premium_until)-Date.now()-2*86400000)<30000);
 await asUser(7);const normal=await scalar('select public.pingr_premium_buy() v');assert.equal(normal.ok,true);
 assert.equal(Date.parse(normal.premium_until),Date.parse(premium.premium_until)+30*86400000);
 await owner();assert.equal(await wallet(7),103);assert.equal(await scalar("select count(*)::int v from pingr_private.wallet_transactions where reason='premium_30d'"),1);
});
test('badge exclusivity, clear state, authorized profile reads and no ID-enumeration of strangers',async()=>{
 await admin();
 assert.equal((await action(40,8,'set_badge',null,'verified')).badge,'verified');
 assert.equal((await action(41,8,'set_badge',null,'scam')).badge,'scam');
 assert.equal((await action(42,9,'set_badge',null,'verified')).badge,'verified');
 await asUser(7);
 assert.deepEqual(await badges([7,8,9,999]),[{user_id:7,badge:'none'},{user_id:8,badge:'scam'}]);
 assert.equal((await scalar("select public.pingr_people('thi') v"))[0].badge,'verified');
 assert.equal((await scalar("select public.pingr_public_profile('third') v")).badge,'verified');
 assert.equal((await scalar('select public.pingr_me() v')).badge,'none');
 await assert.rejects(()=>badges(Array(101).fill(8)),e=>e.code==='22023');
 await assert.rejects(()=>badges([0]),e=>e.code==='22023');
 await asUser(null,'','anon');
 await assert.rejects(()=>badges([8]),e=>e.code==='42501');
 assert.equal((await scalar("select public.pingr_public_profile('third') v")).badge,'none');
 await admin();assert.equal((await action(43,8,'set_badge',null,'none')).badge,'none');
 const users=await scalar("select public.pingr_admin_users('second',25,0) v");
 assert.equal(users.items[0].badge,'none');assert.ok(users.items[0].premium_until);
 await asUser(7);assert.deepEqual(await badges([8,9]),[{user_id:8,badge:'none'}]);
});
test('audit is append-only, private actor omitted, pages and target filters work; failure rolls back wallet/ledger',async()=>{
 await admin();
 const page=await audits(2,0,7);assert.equal(page.items.length,2);assert.equal(page.has_more,true);assert.equal(page.next_offset,2);
 assert.ok(page.items.every(x=>x.user_id===7&&x.actor_ref.startsWith('admin-')&&!('actor_auth_id' in x)));
 await owner();const before=await count('admin_actions'),transactions=await count('wallet_transactions'),bal=await wallet(7);
 for(const sql of ["update pingr_private.admin_actions set reason='x'","delete from pingr_private.admin_actions","truncate pingr_private.admin_actions"])
   await assert.rejects(()=>pg.exec(sql),e=>e.code==='42501');
 await pg.exec(`create function pingr_private.fixture_break_audit() returns trigger language plpgsql as $$begin raise exception 'synthetic write failure';end$$;create trigger fixture_break_audit before insert on pingr_private.admin_actions for each row execute function pingr_private.fixture_break_audit();`);
 await admin();await assert.rejects(()=>action(50,7,'grant_cubes',1,null),/synthetic write failure/);
 await owner();assert.equal(await wallet(7),bal);assert.equal(await count('admin_actions'),before);assert.equal(await count('wallet_transactions'),transactions);
 await pg.exec('drop trigger fixture_break_audit on pingr_private.admin_actions;drop function pingr_private.fixture_break_audit();');
});
test('a normal verified Platega payment still credits exactly once and never appears as admin grant',async()=>{
 await owner();const before=await wallet(7),auditBefore=await count('admin_actions');
 const p=await scalar('select public.pingr_platega_reserve($1,null,1) v',[uid(7)]);
 const provider=reqid(99);
 await scalar('select public.pingr_platega_attach($1,$2,$3,$4) v',[p.payment_id,p.payload,provider,'https://provider.example/pay']);
 await scalar('select public.pingr_platega_settle($1,$2,$3,1,\'CONFIRMED\') v',[p.payment_id,provider,p.payload]);
 await scalar('select public.pingr_platega_settle($1,$2,$3,1,\'CONFIRMED\') v',[p.payment_id,provider,p.payload]);
 assert.equal(await wallet(7),before+1);assert.equal(await count('admin_actions'),auditBefore);
 assert.equal(await scalar("select count(*)::int v from pingr_private.wallet_transactions where ref_id=$1 and reason='topup'",['pay:'+p.payment_id]),1);
});

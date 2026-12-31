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
// 013 follows the unmodified existing admin migration and its fixture setup.
const beforeStaffAcl=await Promise.all([...aclNames,'pingr_profile_badges(bigint[])'].map(acl));
const staffMigration=await src('../migrations/013_staff_label.sql');
await pg.exec(staffMigration);await pg.exec(staffMigration);
const own=()=>scalar('select public.pingr_me() v');
const publicProfile=name=>scalar('select public.pingr_public_profile($1) v',[name]);
const search=q=>scalar('select public.pingr_people($1) v',[q]);
async function designate(target,auth){return pg.query(
 'insert into pingr_private.staff_label_visibility(user_id,auth_id) values($1,$2)',[target,auth]);}
test('migration is repeatable, grants unchanged, empty visibility table and no client write path',async()=>{
 assert.deepEqual(await Promise.all([...aclNames,'pingr_profile_badges(bigint[])'].map(acl)),beforeStaffAcl);
 assert.equal(await count('staff_label_visibility'),0);
 for(const role of ['anon','authenticated','service_role']){
  for(const perm of ['SELECT','INSERT','UPDATE','DELETE','TRUNCATE'])
   assert.equal(await scalar("select has_table_privilege($1,'pingr_private.staff_label_visibility',$2) v",[role,perm]),false);
  for(const fn of ['staff_label_identity_ok(bigint,uuid)','staff_label_visible(bigint)','staff_label_validate()','staff_label_on_relink()'])
   assert.equal(await scalar("select has_function_privilege($1,'pingr_private.'||$2,'EXECUTE') v",[role,fn]),false);
 }
 await asUser(8);assert.equal((await own()).is_admin_label,false);
 await assert.rejects(()=>designate(8,uid(8)),e=>e.code==='42501');
 await owner();await assert.rejects(()=>designate(7,uid(7)),e=>e.code==='22023'); // ordinary user
 await assert.rejects(()=>designate(8,uid(1)),e=>e.code==='22023'); // identity mismatch
});
test('operator-designated identity alone is visible, including other active admin accounts not marked',async()=>{
 await owner();
 await pg.query('insert into pingr_private.admin_readers(auth_id) values($1)',[uid(9)]);
 await designate(8,uid(8));
 await asUser(7);
 const batch=await badges([7,8,9,999]);
 assert.deepEqual(batch,[{user_id:7,badge:'none',is_admin_label:false,premium:true},
                         {user_id:8,badge:'none',is_admin_label:true,premium:false}]);
 assert.equal((await search('sec'))[0].is_admin_label,true);
 assert.equal((await publicProfile('second')).is_admin_label,true);
 assert.equal((await search('thi'))[0].is_admin_label,false); // allowlisted backup, never designated
 assert.equal((await publicProfile('third')).is_admin_label,false);
 const text=JSON.stringify(batch);assert.doesNotMatch(text,/auth_id|premium_until|wallet|allowlist|email/);
 await asUser(8);assert.equal((await own()).is_admin_label,true);
 await asUser(9);assert.equal((await own()).is_admin_label,false);
 await asUser(null,'','anon');
 const anon=await publicProfile('second');
 assert.equal(anon.is_admin_label,false);assert.equal(anon.premium,false);
 await assert.rejects(()=>badges([8]),e=>e.code==='42501');
});
test('role revocation, unverified/blocked identity and profile rebinding remove display without new grants',async()=>{
 await owner();await pg.query('delete from pingr_private.admin_readers where auth_id=$1',[uid(8)]);
 await asUser(7);assert.equal((await publicProfile('second')).is_admin_label,false);
 await owner();assert.equal(await count('staff_label_visibility'),0);
 await pg.query('insert into pingr_private.admin_readers(auth_id) values($1)',[uid(8)]);
 await asUser(7);assert.equal((await publicProfile('second')).is_admin_label,false);
 await owner();await designate(8,uid(8));
 for(const column of ['email_confirmed_at','deleted_at','banned_until','is_anonymous']){
  const set=column==='email_confirmed_at'?'null':column==='banned_until'?"now()+interval '1 day'":column==='is_anonymous'?'true':'now()';
  const reset=column==='email_confirmed_at'?'now()':column==='is_anonymous'?'false':'null';
  await pg.query('update auth.users set '+column+'='+set+' where id=$1',[uid(8)]);
  await asUser(7);assert.equal((await publicProfile('second')).is_admin_label,false);
  await owner();await pg.query('update auth.users set '+column+'='+reset+' where id=$1',[uid(8)]);
 }
 await pg.query('update pingr_private.profiles set auth_id=$1 where id=8',[uid(2)]);
 await asUser(7);assert.equal((await publicProfile('second')).is_admin_label,false);
 await owner();assert.equal(await count('staff_label_visibility'),0);
 await pg.query('update pingr_private.profiles set auth_id=$1 where id=8',[uid(8)]);
 await asUser(7);assert.equal((await publicProfile('second')).is_admin_label,false);
 await owner();await designate(8,uid(8));
 await asUser(7);assert.equal((await publicProfile('second')).is_admin_label,true);
});
test('existing verified/scam actions separate from Admin; scam suppresses display, premium derives from actual expiry',async()=>{
 await admin();
 await assert.rejects(()=>action(61,7,'set_badge',null,'admin'),e=>e.code==='22023');
 await action(62,8,'set_badge',null,'verified');
 await action(63,8,'extend_premium',3,null);
 await asUser(7);let result=await publicProfile('second');
 assert.equal(result.badge,'verified');assert.equal(result.is_admin_label,true);assert.equal(result.premium,true);
 await admin();await action(64,8,'set_badge',null,'scam');
 await asUser(7);result=await publicProfile('second');assert.equal(result.badge,'scam');assert.equal(result.is_admin_label,false);
 await admin();await action(65,8,'set_badge',null,'none');
 await asUser(7);result=await publicProfile('second');assert.equal(result.badge,'none');assert.equal(result.is_admin_label,true);
 await owner();await pg.query("update pingr_private.wallets set premium_until=now()-interval '1 second' where user_id=8");
 await asUser(7);assert.equal((await publicProfile('second')).premium,false);
 await owner();await pg.query('delete from pingr_private.staff_label_visibility where user_id=8');
 await asUser(7);assert.equal((await publicProfile('second')).is_admin_label,false);
 await asUser(8);assert.equal((await scalar('select public.pingr_admin_dashboard() v')).users_total,3); // visibility removal does not revoke admin role
});
test('earlier wallet grants and actual Platega settlement contracts unaffected by display migration',async()=>{
 await owner();const before=await wallet(7),auditBefore=await count('admin_actions');
 await admin();const grant=await action(70,7,'grant_cubes',2,null);assert.equal(grant.stars,before+2);
 assert.equal((await action(70,7,'grant_cubes',2,null)).replayed,true);
 await owner();const p=await scalar('select public.pingr_platega_reserve($1,null,1) v',[uid(7)]);
 const provider=reqid(99);
 await scalar('select public.pingr_platega_attach($1,$2,$3,$4) v',[p.payment_id,p.payload,provider,'https://provider.example/pay']);
 await scalar("select public.pingr_platega_settle($1,$2,$3,1,'CONFIRMED') v",[p.payment_id,provider,p.payload]);
 await scalar("select public.pingr_platega_settle($1,$2,$3,1,'CONFIRMED') v",[p.payment_id,provider,p.payload]);
 assert.equal(await wallet(7),before+3);assert.equal(await count('admin_actions'),auditBefore+1);
 assert.equal(await scalar("select count(*)::int v from pingr_private.wallet_transactions where ref_id=$1 and reason='topup'",['pay:'+p.payment_id]),1);
});

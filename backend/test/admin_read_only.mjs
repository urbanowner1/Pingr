// Offline synthetic regression fixture. Never point this at a live database.
// The fixture simulates verified API JWT claims; production uses Supabase Auth.
import {PGlite} from '@electric-sql/pglite';
import {test,after} from 'node:test';
import {readFile} from 'node:fs/promises';
import assert from 'node:assert/strict';
const pg=new PGlite();after(()=>pg.close());
const id=n=>'10000000-0000-4000-8000-'+String(n).padStart(12,'0');
const sid=n=>'20000000-0000-4000-8000-'+String(n).padStart(12,'0');
await pg.exec(`
create role anon;create role authenticated;create role service_role;
create schema auth;create schema pingr_private;
create table auth.users(id uuid primary key,email_confirmed_at timestamptz,deleted_at timestamptz,banned_until timestamptz,is_anonymous boolean not null default false,email text,encrypted_password text);
create table auth.sessions(id uuid primary key,user_id uuid not null references auth.users(id),aal text,not_after timestamptz);
create function auth.jwt() returns jsonb language sql stable as $$
 select coalesce(nullif(current_setting('pingr.fixture.claims',true),'')::jsonb,'{}'::jsonb)
$$;
create function auth.uid() returns uuid language sql stable as $$ select (auth.jwt()->>'sub')::uuid $$;
create table pingr_private.profiles(id bigint primary key,auth_id uuid,username text not null,email text);
create table pingr_private.wallets(user_id bigint primary key,coins bigint not null,stars bigint not null,premium_until timestamptz,updated_at timestamptz not null default now());
create table pingr_private.payments(id bigint primary key,user_id bigint not null,provider text,pack_id text,stars bigint,amount_rub numeric,status text,created_at timestamptz default now(),paid_at timestamptz,raw jsonb,provider_payment_id text,platega_payload uuid,confirmation_url text);
create table pingr_private.wallet_transactions(id bigint primary key,user_id bigint not null,currency text,delta bigint,reason text,ref_id text,created_at timestamptz not null default now());
insert into pingr_private.profiles values(101,null,'Alice','private-fixture-101@example.invalid'),(102,null,'alpha','private-fixture-102@example.invalid'),(103,null,'Bob','private-fixture-103@example.invalid'),(104,null,'al_ice','private-fixture-104@example.invalid');
insert into pingr_private.wallets(user_id,coins,stars,premium_until) values(101,17,1,null),(102,2,10,now()+interval '1 day'),(103,0,3,null);
insert into pingr_private.payments(id,user_id,provider,pack_id,stars,amount_rub,status,raw,provider_payment_id,confirmation_url) values
 (11,101,'platega',null,1,1,'succeeded','{"private":"not-for-admin"}','provider-secret-fixture','https://secret.invalid'),
 (12,102,'platega','p_5',5,5,'waiting','{}',null,null),
 (13,102,'platega','p_2',2,2,'review','{}',null,null);
insert into pingr_private.wallet_transactions(id,user_id,currency,delta,reason,ref_id) values
 (21,101,'stars',1,'topup','pay:11'),(22,102,'coins',1,'ping','secret-nonce-fixture'),
 (23,102,'stars',2,'unexpected-private-reason@example.invalid','provider-secret-fixture'),
 (24,103,'coins',-1,'buy:private-fixture','private-fixture'),
 (25,101,'stars',-1,'refund:11','provider-secret-fixture');
`);
for(let n=1;n<=8;n++){
  await pg.query('insert into auth.users(id,email_confirmed_at,email,encrypted_password) values($1,$2,$3,$4)',
     [id(n),n===5?null:'2026-01-01',`fixture-${n}@example.invalid`,'not-for-admin']);
  await pg.query('insert into auth.sessions(id,user_id,aal,not_after) values($1,$2,$3,$4)',
    [sid(n),id(n),n===3?'aal1':'aal2',n===7?'2000-01-01':null]);
}
await pg.query("update auth.users set banned_until=now()+interval '1 day' where id=$1",[id(6)]);
await pg.query('update auth.users set is_anonymous=true where id=$1',[id(8)]);
const fixtureMigration=await readFile(new URL('../migrations/011_admin_read_only.sql',import.meta.url),'utf8');
await pg.exec(fixtureMigration);await pg.exec(fixtureMigration);
const scalar=async(q,args=[])=>(await pg.query(q,args)).rows[0].v;
const claims=(n,aal='aal2',session=n,extra={})=>({sub:id(n),role:'authenticated',aal,session_id:sid(session),...extra});
async function asUser(c,role='authenticated'){
  await pg.exec('reset role');
  await pg.query("select set_config('pingr.fixture.claims',$1,false)",[JSON.stringify(c)]);
  await pg.exec('set role '+role);
}
const read=(method='dashboard',args=[])=>scalar('select public.pingr_admin_'+method+'('+args.map((_,i)=>'$'+(i+1)).join(',')+') v',args);
async function denied(c){
  await asUser(c);
  for(const name of ['dashboard','users','payments','ledger'])await assert.rejects(()=>read(name),e=>e.code==='42501');
}
test('migration is repeatable and empty; no client-writable role or private helper access',async()=>{
  assert.equal(await scalar('select count(*)::int v from pingr_private.admin_readers'),0);
  for(const role of ['anon','authenticated','service_role']){
    for(const action of ['SELECT','INSERT','UPDATE','DELETE','TRUNCATE'])assert.equal(await scalar("select has_table_privilege($1,'pingr_private.admin_readers',$2) v",[role,action]),false);
    assert.equal(await scalar("select has_function_privilege($1,'pingr_private.admin_reader_session_ok(boolean)','execute') v",[role]),false);
    for(const name of ['pingr_admin_can_enroll()','pingr_admin_dashboard()','pingr_admin_users(text,integer,integer)','pingr_admin_payments(integer,integer,bigint)','pingr_admin_ledger(integer,integer,bigint)'])assert.equal(await scalar("select has_function_privilege($1,'public.'||$2,'execute') v",[role,name]),role==='authenticated');
  }
  await denied(claims(1));assert.equal(await read('can_enroll'),false);
  await asUser({},'anon');await assert.rejects(()=>read(),e=>e.code==='42501');
  await pg.exec('reset role');
  for(const n of [1,3,4,5,6,7,8])await pg.query('insert into pingr_private.admin_readers(auth_id) values($1)',[id(n)]);
});
test('precheck is self-only; AAL1, regular user AAL2 and inactive/ambiguous identities cannot read data',async()=>{
  await denied(claims(2));assert.equal(await read('can_enroll'),false);
  await denied(claims(3,'aal1'));assert.equal(await read('can_enroll'),true);
  await denied(claims(3,'aal2')); // matching session is still AAL1
  await denied(claims(1,'aal1'));assert.equal(await read('can_enroll'),true);
  await denied(claims(1,'aal2',2));assert.equal(await read('can_enroll'),false);
  await denied(claims(1,'aal2',1,{session_id:'not-uuid'}));
  await denied(claims(1,'aal2',1,{session_id:null}));
  for(const n of [5,6,7,8]){await denied(claims(n));assert.equal(await read('can_enroll'),false);}
  await denied(claims(2,'aal2',2,{user_metadata:{is_admin:true}}));assert.equal(await read('can_enroll'),false);
});
test('authorized AAL2 admin reads exact aggregates and scoped literal, bounded pages in a read-only transaction',async()=>{
  await asUser(claims(1));assert.equal(await read('can_enroll'),true);
  await pg.exec('begin read only;');
  const dash=await read();
  assert.deepEqual(dash,{users_total:4,wallets_total:3,stars_total:14,coins_total:19,payments_total:3,payments_confirmed:1,payments_pending:1,payments_review:1,confirmed_amount_rub:1,ledger_entries_total:5});
  const page=await read('users',['AL',2,0]);assert.deepEqual(page.items.map(x=>x.username),['al_ice','alpha']);assert.equal(page.has_more,true);assert.equal(page.next_offset,2);
  const last=await read('users',['al',2,2]);assert.equal(last.items[0].username,'Alice');assert.equal(last.items[0].stars,1);assert.equal(last.has_more,false);assert.equal(last.next_offset,null);
  assert.deepEqual((await read('users',['al_',50,0])).items.map(x=>x.username),['al_ice']);
  assert.deepEqual((await read('users',['%',50,0])).items,[]);
  assert.deepEqual((await read('payments',[25,0,101])).items.map(x=>x.id),[11]);
  assert.deepEqual((await read('ledger',[25,0,102])).items.map(x=>x.id),[23,22]);
  const full=(await read('payments')).items;
  const ledger=(await read('ledger')).items;
  assert.equal(ledger.find(x=>x.id===21).reference,'pay:11');
  assert.equal(ledger.find(x=>x.id===23).reason,'other');
  assert.equal(ledger.find(x=>x.id===23).reference,null);
  assert.equal(ledger.find(x=>x.id===25).reference,'refund:11');
  const visible=JSON.stringify([full,ledger,page,dash]);
  assert.doesNotMatch(visible,/email|@example|raw|provider_payment_id|platega_payload|confirmation_url|private-fixture|private-reason|provider-secret|secret-nonce|encrypted_password/);
  await pg.exec('commit;');
  for(const invalid of [[-1,0,null],[101,0,null],[25,-1,null],[25,10001,null],[25,0,0],[null,0,null]])await assert.rejects(()=>read('payments',invalid),e=>e.code==='22023');
  await assert.rejects(()=>read('users',['x'.repeat(65),25,0]),e=>e.code==='22023');
});
test('independent verified backup admin works; revocation blocks immediately and balances are unchanged',async()=>{
  await asUser(claims(4));assert.equal(await read('can_enroll'),true);assert.equal((await read()).stars_total,14);
  await pg.exec('reset role');
  await pg.query('delete from pingr_private.admin_readers where auth_id=$1',[id(4)]);
  await denied(claims(4));assert.equal(await read('can_enroll'),false);
  await asUser(claims(1));await assert.rejects(()=>pg.query('insert into pingr_private.admin_readers(auth_id) values($1)',[id(2)]),e=>e.code==='42501');
  await pg.exec('reset role');assert.equal(await scalar('select stars::int v from pingr_private.wallets where user_id=101'),1);
});

import {PGlite} from '@electric-sql/pglite';
import {readFile} from 'node:fs/promises';
import {test,after} from 'node:test';
import assert from 'node:assert/strict';
import {paymentEndpoints,parseFinancial,canonical} from '../../supabase/functions/_shared/platega.mjs';
const pg=new PGlite();after(()=>pg.close());
const file=async p=>await readFile(new URL(p,import.meta.url),'utf8');
await pg.exec(await file('./fixtures/wallet_platega.sql'));
const migration=await file('../migrations/009_platega.sql');await pg.exec(migration);await pg.exec(migration);
const scalar=async(q,args=[])=>(await pg.query(q,args)).rows[0].v;
const id='22222222-2222-4222-8222-222222222222',uid='00000000-0000-4000-8000-000000000007';
const env={PLATEGA_ENABLED:'true',PLATEGA_API_KEY:'fake-for-test',PLATEGA_MERCHANT_ID:'merchant-fixture',SUPABASE_URL:'https://test-db.invalid',SUPABASE_SERVICE_ROLE_KEY:'fake-service-role'};
const opts={'content-type':'application/json'},hdr={'x-merchantid':env.PLATEGA_MERCHANT_ID,'x-secret':env.PLATEGA_API_KEY};
const req=(data,headers={})=>new Request('https://unit-test.invalid',{method:'POST',headers:{...opts,...headers},body:typeof data==='string'?data:JSON.stringify(data)});
let providerGets=0,creates=0,claim,remote,staged;let providerId=id;const j=(data,status=200)=>new Response(JSON.stringify(data),{status,headers:opts});
async function mock(url,init){
  if(url===env.SUPABASE_URL+'/auth/v1/user') return init.headers.authorization==='Bearer good'?j({id:uid,email:'buyer@example.com'}):j({},401);
  if(url.startsWith(env.SUPABASE_URL+'/rest/v1/rpc/')){
    assert.equal(init.redirect,'error');assert.equal(init.headers.Authorization,'Bearer fake-service-role');
    const fn=url.split('/').pop();assert.match(fn,/^pingr_platega_(reserve|lookup|attach|settle)$/);
    const pairs=Object.entries(JSON.parse(init.body));for(const [k] of pairs)assert.match(k,/^p_[a-z]+$/);
    try{const data=await scalar('select public.'+fn+'('+pairs.map(([k],i)=>k+'=>$'+(i+1)).join(',')+') as v',pairs.map(([,v])=>v));return j(data);}
    catch(e){return j({message:e.message},400);}
  }
  assert.equal(init.headers['X-Secret'],'fake-for-test');assert.equal(init.headers['X-MerchantId'],'merchant-fixture');assert.equal(init.redirect,'error');
  if(url==='https://api.payplatform.cc/v2/transaction/process'){
    creates++;staged=JSON.parse(init.body);claim=staged.payload;return j({transactionId:providerId,redirect:'https://rotating.merchant.example/checkout?form=123'});
  }
  if(url==='https://api.payplatform.cc/transaction/'+providerId){providerGets++;return j(remote);}
  throw Error('unapproved network'); // No native fetch or network is ever used.
}
const {checkout,webhook}=paymentEndpoints(k=>env[k],mock);
const buyer=data=>checkout(req(data,{authorization:'Bearer good'}));
const cb=(patch={})=>({id,payload:claim,status:'CONFIRMED',currency:'RUB',amount:'1.09',...patch});
const actual=()=>({id,payload:claim,status:'CONFIRMED',mechantId:env.PLATEGA_MERCHANT_ID,paymentDetails:{amount:'1.0900000000000000',currency:'RUB'},paidAmount:'1.09',comissionType:0,comission:'0.0900000000000000',refundedAmount:0});
const book=async()=>await scalar('select coalesce(sum(delta),0)::int as v from pingr_private.wallet_transactions');
test('migration is repeatable, history survives, service-only grants and private wallet paths',async()=>{
  assert.equal(await scalar("select count(*)::int v from pingr_private.payments where provider='yookassa' and status='succeeded'"),1);
  const names=['public.pingr_platega_reserve(uuid,text,integer)','public.pingr_platega_attach(bigint,uuid,uuid,text)','public.pingr_platega_lookup(uuid,uuid)','public.pingr_platega_settle(bigint,uuid,uuid,numeric,text)'];
  for(const name of names){for(const role of ['anon','authenticated','service_role']) assert.equal(await scalar("select has_function_privilege($1,$2,'EXECUTE') v",[role,name]),role==='service_role');}
  for(const name of ['public.pingr_stars_confirm(bigint,text,jsonb)','public.pingr_stars_revoke(bigint)','public.pingr_stars_create_payment(text)','pingr_private.wallet_apply(bigint,text,bigint,text,text)']){
    for(const role of ['anon','authenticated'])assert.equal(await scalar("select has_function_privilege($1,$2,'EXECUTE') v",[role,name]),false);
  }
});
test('checkout rejects unsigned orders, price/star injection and disabled products, makes no API call',async()=>{
  assert.equal((await checkout(req({amount_rub:1}))).status,401);assert.equal((await checkout(req({amount_rub:1},{authorization:'Bearer bad'}))).status,401);
  env.PLATEGA_ENABLED='false';assert.equal((await buyer({amount_rub:1})).status,503);env.PLATEGA_ENABLED='true';
  for(const bad of [{},{amount_rub:0},{amount_rub:10001},{amount_rub:'1'},{amount_rub:0.1},{pack_id:'p50',amount_rub:1},{amount_rub:1,stars:1000}])assert.equal((await buyer(bad)).status,400);
  assert.equal((await buyer({pack_id:'retired'})).status,404);assert.equal(creates,0);assert.equal(await book(),0);
});
test('custom 1 ₽ checkout, double click reuses bound form; package price plus bonus from catalog',async()=>{
  const a=await buyer({amount_rub:1});assert.equal(a.status,200);const obj=await a.json();
  assert.equal(obj.amount_rub,1);assert.equal(obj.stars,1);assert.equal(typeof obj.payment_id,'number');assert.deepEqual(Object.keys(obj).sort(),['amount_rub','checkout_url','payment_id','stars']);
  assert.deepEqual(staged.paymentDetails,{amount:1,currency:'RUB'});assert.deepEqual(staged.metadata,{user_email:'buyer@example.com',userId:uid});assert.equal(staged.return,'https://web.pingr.pw/account/');
  assert.deepEqual(await (await buyer({amount_rub:1})).json(),obj);assert.equal(creates,1);assert.equal(await book(),0);
  const p=await scalar("select public.pingr_platega_reserve($1,'p50',null) v",[uid]);assert.equal(p.stars,55);assert.equal(p.amount_rub,45);
  await assert.rejects(()=>scalar("select public.pingr_platega_reserve($1,'p50',null) v",[uid]),/checkout_in_progress/);
  await assert.rejects(()=>scalar('select public.pingr_payment_cancel($1) v',[obj.payment_id]),/нельзя/);
});
test('webhook: strict empty probe, no unauthenticated writes, mismatches never credit, pending retries',async()=>{
  assert.equal((await webhook(req(''))).status,200);assert.equal((await webhook(req(' '))).status,401);
  assert.equal((await webhook(req(cb()))).status,401);assert.equal((await webhook(req(cb(),{...hdr,'x-secret':'wrong'}))).status,401);
  assert.equal((await webhook(req(cb({payload:'11111111-1111-4111-8111-111111111111'}),hdr))).status,409);
  assert.equal(providerGets,0);
  for(const change of [{mechantId:'other'},{id:'11111111-1111-4111-8111-111111111111'},{payload:'other'},{comissionType:1},{paidAmount:1},{comission:0.08},{paymentDetails:{amount:1.09,currency:'USD'}},{paymentDetails:{amount:'1.090000000000000000001',currency:'RUB'}}]){
    remote={...actual(),...change};assert.equal((await webhook(req(cb(),hdr))).status,409);
  }
  remote={...actual(),status:'PENDING'};assert.equal((await webhook(req(cb(),hdr))).status,503);assert.equal(await book(),0);
});
test('1.09 - 0.09 = 1.00 verified; callback/return never credited alone; duplicate and out-of-order idempotent',async()=>{
  remote=actual();env.PLATEGA_ENABLED='false';assert.equal((await webhook(req(cb({amount:1}),hdr))).status,200);
  assert.equal((await webhook(req(cb(),hdr))).status,200);assert.equal(await book(),1);
  assert.equal(await scalar("select status as v from pingr_private.payments where provider_payment_id=$1",[id]),'succeeded');
  remote={...actual(),status:'CANCELED'};assert.equal((await webhook(req(cb({status:'CANCELED'}),hdr))).status,200);
  assert.equal(await scalar("select status as v from pingr_private.payments where provider_payment_id=$1",[id]),'succeeded');
  remote={...actual(),status:'PARTIALLY_REFUNDED',refundedAmount:'0.50'};assert.equal((await webhook(req(cb({status:'PARTIALLY_REFUNDED',amount:0.5}),hdr))).status,200);
  assert.equal(await scalar("select status as v from pingr_private.payments where provider_payment_id=$1",[id]),'review');
  remote=actual();assert.equal((await webhook(req(cb(),hdr))).status,200);assert.equal(await book(),1);
  assert.equal(await scalar("select count(*)::integer v from pingr_private.wallet_transactions"),1);
  env.PLATEGA_ENABLED='true';
});
test('financial JSON preserves cent precision, literal text and strict wrong amounts',()=>{
  const p=parseFinancial('{"paidAmount":1.090000000000000000000000001,"comissionType":0,"description":"say \\"paidAmount\\":23"}');
  assert.equal(p.paidAmount,'1.090000000000000000000000001');assert.equal(p.comissionType,0);assert.equal(p.description,'say "paidAmount":23');
  assert.throws(()=>canonical({...actual(),paidAmount:p.paidAmount},cb(),{payload:claim,amount_rub:1},env.PLATEGA_MERCHANT_ID));
  assert.equal(canonical({...actual(),comissionType:1,paymentDetails:{currency:'RUB',amount:1},paidAmount:1},cb({amount:1}),{payload:claim,amount_rub:1},env.PLATEGA_MERCHANT_ID),'CONFIRMED');
});
// Separate orders, simulated real provider fees; no real checkout or live requests.
test('SBP 1.14−0.14 and crypto 1.05−0.05 each credit exactly one cube, not the gross amount',async()=>{
  for(const [suffix,method,gross,fee,badFee] of [
    ['333333333333','SBPQR','1.14','0.14','0.13'],
    ['444444444444','Crypto','1.05','0.05','0.04'],
  ]){
    const before=await book();
    providerId='22222222-2222-4222-8222-'+suffix;
    const purchase=await buyer({amount_rub:1});assert.equal(purchase.status,200);
    const order=await purchase.json();assert.equal(order.amount_rub,1);assert.equal(order.stars,1);
    const correct={...actual(),id:providerId,paymentMethod:method,paidAmount:gross,comission:fee,paymentDetails:{amount:gross,currency:'RUB'}};
    const notify=async(amount)=>await webhook(req(cb({id:providerId,amount}),hdr));
    // Authentic notification is never enough without a valid matching API amount.
    for(const invalid of [{comission:badFee},{comissionType:1},{paidAmount:'1.00'},{paymentDetails:{amount:gross,currency:'USD'}},{status:'PENDING'}]){
      remote={...correct,...invalid};
      assert.equal((await notify(gross)).status,invalid.status==='PENDING'?503:409);
      assert.equal(await book(),before);
    }
    remote=correct;
    assert.equal((await notify('1.01')).status,409);
    assert.equal(await book(),before);
    // Both provider amount representations are accepted after canonical verification.
    assert.equal((await notify(gross)).status,200);
    assert.equal((await notify('1.00')).status,200);
    assert.equal(await book(),before+1);
    assert.equal(await scalar('select count(*)::int v from pingr_private.wallet_transactions where ref_id=$1',['pay:'+order.payment_id]),1);
  }
  providerId=id;
});
test('rate limit per profile; unsupported recipient, no external charge and no credits',async()=>{
  const second='00000000-0000-4000-8000-000000000008';
  for(let i=1;i<=5;i++)await scalar('select public.pingr_platega_reserve($1,null,$2) v',[second,i]);
  await assert.rejects(()=>scalar('select public.pingr_platega_reserve($1,null,9) v',[second]),/too_many_orders/);
  await assert.rejects(()=>scalar('select public.pingr_platega_reserve($1,null,9) v',[id]),/profile_required/);
});

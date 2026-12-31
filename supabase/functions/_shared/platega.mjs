// Shared by the real Edge functions and offline integration tests. No provider SDK, logging or floating-point money comparisons.
const BASE = 'https://api.payplatform.cc';
const RETURN = 'https://web.pingr.pw/account/';
const EVENTS = new Set(['CONFIRMED','CANCELED','CHARGEBACKED','DISPUTED','PARTIALLY_REFUNDED']);
const REVIEWS = new Set(['CHARGEBACKED','DISPUTED','PARTIALLY_REFUNDED','REFUNDED']);
const CORS = {'Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization, apikey, content-type, x-client-info','Access-Control-Allow-Methods':'POST, OPTIONS'};
class Failure extends Error {constructor(status,code){super(code);this.status=status;}}
function fail(status,code){throw new Failure(status,code);}
function checked(yes,status,code){if(!yes)fail(status,code);}
const object=v=>v!==null&&typeof v==='object'&&!Array.isArray(v);
const uuid=v=>typeof v==='string'&&/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/i.test(v)&&v.toLowerCase();
function reply(status,data,web=false){return new Response(JSON.stringify(data),{status,headers:{'Content-Type':'application/json','Cache-Control':'no-store',...(web?CORS:{})}});}
async function limited(msg,limit){
  if(Number(msg.headers.get('content-length'))>limit) fail(413,'body_too_large');
  const r=msg.body?.getReader(); if(!r)return '';
  let n=0; const chunks=[];
  try{while(true){const {done,value}=await r.read();if(done)break;n+=value.length;if(n>limit)fail(413,'body_too_large');chunks.push(value);}}
  finally{await r.cancel().catch(()=>{});}
  const buf=new Uint8Array(n);let off=0;for(const c of chunks){buf.set(c,off);off+=c.length;}
  return new TextDecoder('utf-8',{fatal:true}).decode(buf);
}
// Keep the ORIGINAL lexical value of numeric money fields, including extra precision.
// Match complete quoted JSON strings so quoted fragments inside a string are never rewritten.
export function parseFinancial(text){
  const moneyKeys=new Set(['amount','paidAmount','comission','refundedAmount','pendingAmount']);
  const quoted=text.replace(/("(?:[^"\\]|\\.)*")(\s*:\s*)(-?(?:0|[1-9]\d*)(?:\.\d+)?(?:[eE][+-]?\d+)?)|"(?:[^"\\]|\\.)*"/g,
    (match,key,colon,num)=> key&&moneyKeys.has(JSON.parse(key))?key+colon+JSON.stringify(num):match);
  return JSON.parse(quoted);
}
function money(v){
  const s=typeof v==='number'||typeof v==='string'?String(v):'';
  const m=/^(0|[1-9]\d{0,8})(?:\.(\d{1,32}))?$/.exec(s);
  checked(m&&!/[1-9]/.test((m[2]??'').slice(2)),409,'verification_mismatch');
  return BigInt(m[1])*100n+BigInt(((m[2]??'')+'00').slice(0,2));
}
function safeCheckout(s){
  if(typeof s!=='string'||s.length>4096||!/^https:\/\//.test(s)||/[\\\x00-\x20\x7f]/.test(s)) return false;
  try {const u=new URL(s);return u.protocol==='https:'&&!u.username&&!u.password&&!u.port&&/^[a-z0-9-]+(?:\.[a-z0-9-]+)+$/i.test(u.hostname)&&!/\.(?:localhost|local|internal|test|invalid)$/i.test(u.hostname)&&!/^\d+(?:\.\d+){3}$/.test(u.hostname);}
  catch{return false;}
}
export function canonical(tx,cb,o,merchant){
  checked(object(tx)&&uuid(tx.id)===uuid(cb.id)&&tx.payload===o.payload&&cb.payload===o.payload,409,'verification_mismatch');
  for(const k of ['mechantId','merchantId']) if(k in tx) checked(typeof tx[k]==='string'&&tx[k].toLowerCase()===merchant.toLowerCase(),409,'verification_mismatch');
  checked(tx.paymentDetails?.currency==='RUB'&&cb.currency==='RUB',409,'verification_mismatch');
  const expect=money(o.amount_rub), gross=money(tx.paymentDetails.amount), eventAmt=money(cb.amount);
  checked(expect>0n&&gross>0n,409,'verification_mismatch');
  if(gross!==expect) checked(tx.comissionType===0&&gross-money(tx.comission)===expect,409,'verification_mismatch');
  // Refunds may have a separate event amount. They never mint stars, and the trusted
  // transaction status (not a stale incoming event) is authoritative.
  if(REVIEWS.has(tx.status)||tx.fullyRefunded===true||('refundedAmount' in tx&&tx.refundedAmount!==null&&money(tx.refundedAmount)>0n))return 'REVIEW';
  checked(['PENDING','CONFIRMED','CANCELED'].includes(tx.status),409,'unrecognized_status');
  if(REVIEWS.has(cb.status)) fail(409,'awaiting_provider_status'); // Never credit on an inconsistent reversal.
  checked(eventAmt===expect||eventAmt===gross,409,'verification_mismatch');
  if(tx.status==='CONFIRMED'){
    if(gross!==expect||tx.paidAmount!=null)checked(money(tx.paidAmount)===gross,409,'verification_mismatch');
    checked(cb.status==='CONFIRMED',409,'awaiting_provider_status');
  }
  // Don't acknowledge a newer final event while the provider GET is still pending.
  if(tx.status==='PENDING'&&cb.status!=='PENDING')fail(503,'awaiting_provider_status');
  return tx.status;
}
function validateClient(b){
  checked(object(b)&&Object.keys(b).length===1,400,'invalid_order');
  if(Object.hasOwn(b,'pack_id')){checked(typeof b.pack_id==='string'&&/^[a-zA-Z0-9_-]{1,80}$/.test(b.pack_id),400,'invalid_order');return {p_pack:b.pack_id,p_amount:null};}
  checked(Object.hasOwn(b,'amount_rub')&&Number.isInteger(b.amount_rub)&&b.amount_rub>=1&&b.amount_rub<=10000,400,'invalid_order');return {p_pack:null,p_amount:b.amount_rub};
}
const safeError=e=>e instanceof Failure?e:new Failure(503,'service_unavailable');
async function secureEq(a,b){
  const enc=new TextEncoder(), [x,y]=await Promise.all([a,b].map(x=>crypto.subtle.digest('SHA-256',enc.encode(x))));
  const A=new Uint8Array(x),B=new Uint8Array(y);let diff=0;for(let i=0;i<A.length;i++)diff|=A[i]^B[i];return diff===0;
}
// Make small, bounded requests. Never follow redirects with credentials; never echo upstream errors.
export function paymentEndpoints(env,fetcher=fetch){
  const secret=env('PLATEGA_API_KEY')??'', merchant=env('PLATEGA_MERCHANT_ID')??'';
  const sup=env('SUPABASE_URL')??'', service=env('SUPABASE_SERVICE_ROLE_KEY')??'';
  function ready(){checked(secret&&merchant&&sup&&service,503,'payments_unavailable');}
  const jh={'Content-Type':'application/json'};
  async function provider(path,data){
    const res=await fetcher(BASE+path,{method:data?'POST':'GET',headers:{...jh,'X-MerchantId':merchant,'X-Secret':secret},
      ...(data?{body:JSON.stringify(data)}:{}),redirect:'error',signal:AbortSignal.timeout(12000)});
    if(!res.ok){await res.body?.cancel();fail(502,'provider_unavailable');}
    try{return parseFinancial(await limited(res,65536));}catch{fail(502,'provider_unavailable');}
  }
  async function rpc(name,params){
    const res=await fetcher(sup+'/rest/v1/rpc/pingr_platega_'+name,{method:'POST',headers:{...jh,apikey:service,Authorization:'Bearer '+service},body:JSON.stringify(params),redirect:'error',signal:AbortSignal.timeout(8000)});
    const b=JSON.parse(await limited(res,16384));
    if(!res.ok){
      const ids={profile_required:403,invalid_order:400,pack_unavailable:404,checkout_in_progress:409,too_many_orders:429,order_conflict:409};
      if(object(b)&&Object.hasOwn(ids,b.message))fail(ids[b.message],b.message);
      fail(503,'service_unavailable');
    }return b;
  }
  async function user(req){
    const h=req.headers.get('authorization');checked(typeof h==='string'&&/^Bearer [^\s,]{1,8192}$/i.test(h),401,'sign_in_required');
    const res=await fetcher(sup+'/auth/v1/user',{headers:{authorization:h,apikey:service},redirect:'error',signal:AbortSignal.timeout(8000)});
    if(!res.ok){await res.body?.cancel();fail(res.status===401||res.status===403?401:503,res.status===401||res.status===403?'sign_in_required':'service_unavailable');}
    const u=JSON.parse(await limited(res,65536));checked(uuid(u.id)&&!u.is_anonymous,403,'profile_required');
    checked(typeof u.email==='string'&&u.email.length<=254&&/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(u.email),403,'profile_email_required');
    return u;
  }
  async function checkout(req){
    if(req.method==='OPTIONS')return new Response(null,{status:204,headers:CORS});
    try{
      checked(req.method==='POST',405,'method_not_allowed');ready();checked(env('PLATEGA_ENABLED')==='true',503,'payments_unavailable');
      const u=await user(req);let body;const text=await limited(req,1024);try{body=JSON.parse(text);}catch{fail(400,'invalid_order');}
      const args=validateClient(body), o=await rpc('reserve',{p_auth:u.id,...args});
      checked(Number.isSafeInteger(o.payment_id)&&o.payment_id>0&&Number.isSafeInteger(o.stars)&&o.stars>0,503,'service_unavailable');
      let url=o.checkout_url;
      if(o.fresh===true){
        checked(uuid(o.payload),503,'service_unavailable');
        const p=await provider('/v2/transaction/process',{paymentDetails:{amount:o.amount_rub,currency:'RUB'},description:'Pingr: пополнение кубков ('+o.stars+')',return:RETURN,failedUrl:'https://web.pingr.pw/buy/',payload:o.payload,metadata:{user_email:u.email,userId:u.id}});
        const tx=uuid(p?.transactionId);url=p?.redirect??p?.url;checked(tx&&safeCheckout(url),502,'invalid_checkout');
        // If this write fails the form is NOT sent to the buyer. Never blindly retry creation.
        await rpc('attach',{p_id:o.payment_id,p_payload:o.payload,p_tx:tx,p_url:url});
      }else checked(o.fresh===false&&safeCheckout(url),503,'service_unavailable');
      return reply(200,{payment_id:o.payment_id,checkout_url:url,stars:o.stars,amount_rub:o.amount_rub},true);
    }catch(error){const e=safeError(error);return reply(e.status,{error:e.message},true);}
  }
  async function webhook(req){
    try{
      checked(req.method==='POST',405,'method_not_allowed');
      const m=req.headers.get('x-merchantid'),s=req.headers.get('x-secret');
      if(!m&&!s){
        // Some Platega dashboards validate a URL with a strictly empty POST. A probe
        // does not access credentials, database or API. Whitespace / {} is not empty.
        const raw=await limited(req,16384);if(raw==='')return new Response('OK');
        fail(401,'unauthorized');
      }
      ready();const a=await secureEq(m??'',merchant),b=await secureEq(s??'',secret);checked(a&&b,401,'unauthorized');
      let cb;const raw=await limited(req,16384);try{cb=parseFinancial(raw);}catch{fail(400,'invalid_callback');}
      checked(object(cb)&&uuid(cb.id)&&uuid(cb.payload)&&EVENTS.has(cb.status)&&cb.currency==='RUB',400,'invalid_callback');
      const id=uuid(cb.id),o=await rpc('lookup',{p_tx:id,p_payload:cb.payload});
      checked(o&&o.payload===cb.payload,409,'unknown_payment');
      const tx=await provider('/transaction/'+id),state=canonical(tx,cb,o,merchant);
      await rpc('settle',{p_id:o.payment_id,p_tx:id,p_payload:o.payload,p_expected:o.amount_rub,p_state:state});
      return new Response('OK',{headers:{'Cache-Control':'no-store'}});
    }catch(error){const e=safeError(error);return reply(e.status,{error:e.message});}
  }
  return {checkout,webhook};
}

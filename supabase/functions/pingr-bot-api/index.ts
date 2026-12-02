import {parsePoll,parseSend,validToken} from './contract.mjs';
import {botUpdate,replyText} from '../pingr-bot/contract.mjs';
const base = Deno.env.get('SUPABASE_URL')!;
const service = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const headers = {'Content-Type':'application/json','Access-Control-Allow-Origin':'*','Access-Control-Allow-Headers':'authorization,content-type'};
function response(status:number,value:unknown) { return new Response(JSON.stringify(value),{status,headers}); }
class Failure extends Error { constructor(public status:number) {super('Bot API request failed');} }
async function readJson(r:Request|Response,max:number) {
 const reader=r.body?.getReader();if(!reader) throw new Failure(400);
 const chunks:Uint8Array[]=[];let size=0;
 try {while(true){const {value,done}=await reader.read();if(done)break;size+=value.byteLength;if(size>max)throw new Failure(413);chunks.push(value);}}
 finally{await reader.cancel().catch(()=>{});}
 const data=new Uint8Array(size);let offset=0;for(const c of chunks){data.set(c,offset);offset+=c.byteLength;}
 return JSON.parse(new TextDecoder().decode(data));
}
async function rpc(name:string,body:unknown) {
 const r=await fetch(`${base}/rest/v1/rpc/${name}`,{method:'POST',headers:{apikey:service,Authorization:`Bearer ${service}`,'Content-Type':'application/json'},body:JSON.stringify(body),signal:AbortSignal.timeout(10000)});
 const result=await readJson(r,16*1024*1024);
 if(!r.ok)throw new Failure(result.code==='28000'?401:result.code==='42501'?403:400);
 return result;
}
Deno.serve(async(req:Request)=>{
 if(req.method==='OPTIONS')return response(200,{});
 if(req.method!=='POST')return response(405,{ok:false,error:'Use POST'});
 try{
   const token=req.headers.get('authorization')?.replace(/^Bearer /,'')??'';
   if(!validToken(token))return response(401,{ok:false,error:'Invalid or disabled bot token'});
   const hash=Array.from(new Uint8Array(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(token)))).map(b=>b.toString(16).padStart(2,'0')).join('');
   const method=new URL(req.url).pathname.split('/').filter(Boolean).at(-1);
   const body=await readJson(req,131072);
   if(method==='getMe')return response(200,{ok:true,result:await rpc('relay_bot_me',{p_hash:hash})});
   if(method==='getUpdates'){
     const {offset,limit,timeout}=parsePoll(body), deadline=Date.now()+timeout*1000;
     while(true){
       const rows=await rpc('relay_updates',{p_hash:hash,p_offset:offset,p_limit:limit});
       if(rows.length || Date.now()>=deadline)return response(200,{ok:true,result:rows.map(botUpdate)});
       await new Promise(resolve=>setTimeout(resolve,Math.min(2000,Math.max(1,deadline-Date.now()))));
     }
   }
   if(method==='sendMessage'){
     const {chat,request,reply}=parseSend(body), text=replyText(body);
     const id=await rpc('relay_bot_send',{p_hash:hash,p_chat:chat,p_text:text,p_request:request,p_reply:reply});
     return response(200,{ok:true,result:{message_id:id}});
   }
   return response(404,{ok:false,error:'Unknown method'});
 }catch(e){const status=e instanceof Failure?e.status:400;return response(status,{ok:false,error:status===401?'Invalid or disabled bot token':status===403?'Chat unavailable':'Invalid request or temporary server error'});}
});

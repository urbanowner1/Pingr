// No key, endpoint, message or upstream error body is written to logs.
import { endpointUrl, publicAddress, replyText, botUpdate } from './contract.mjs';
const base = Deno.env.get('SUPABASE_URL')!;
const service = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
const allowed = Deno.env.get('PINGR_BOT_ALLOWED_HOSTS') ?? '';
const cors = {'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, apikey, content-type', 'Content-Type': 'application/json'};
function response(status: number, body: unknown) { return new Response(JSON.stringify(body), {status, headers: cors}); }
async function boundedBody(r: Request | Response, maximum: number) {
  const reader = r.body?.getReader();
  if (!reader) throw new Error('No body');
  const chunks: Uint8Array[] = []; let size = 0;
  try { while (true) { const {value, done} = await reader.read(); if (done) break; size += value.byteLength; if (size > maximum) throw new Error('Body too large'); chunks.push(value); } }
  finally { await reader.cancel().catch(() => {}); }
  const result = new Uint8Array(size); let offset = 0;
  for (const chunk of chunks) {result.set(chunk, offset); offset += chunk.byteLength;}
  return JSON.parse(new TextDecoder().decode(result));
}
async function rpc(name: string, body: unknown) {
  const r = await fetch(`${base}/rest/v1/rpc/${name}`, {method: 'POST', headers: {apikey: service, Authorization: `Bearer ${service}`, 'Content-Type': 'application/json'}, body: JSON.stringify(body), signal: AbortSignal.timeout(10000)});
  if (!r.ok) { await r.body?.cancel(); throw new Error('RPC failed'); }
  return await boundedBody(r, 100000);
}
Deno.serve(async (req: Request) => {
  if (req.method === 'OPTIONS') return response(200, {});
  if (req.method !== 'POST') return response(405, {ok: false});
  let message: number | undefined, claimed = false;
  try {
    const authorization = req.headers.get('authorization') ?? '';
    if (!authorization.startsWith('Bearer ')) return response(401, {ok: false});
    const auth = await fetch(`${base}/auth/v1/user`, {headers: {apikey: service, Authorization: authorization}, signal: AbortSignal.timeout(10000)});
    if (!auth.ok) {await auth.body?.cancel(); return response(401, {ok: false});}
    const user = await boundedBody(auth, 100000);
    const body = await boundedBody(req, 4096);
    if (!Number.isSafeInteger(body.message_id) || body.message_id <= 0) return response(400, {ok: false});
    message = body.message_id;
    const claim = await rpc('relay_claim', {p_message: message, p_auth: user.id});
    if (claim.status === 'done' || claim.status === 'busy') return response(200, {ok: true});
    claimed = true;
    const url = endpointUrl(claim.url, allowed);
    const addresses = (await Promise.all(['A','AAAA'].map(async type => {
      try { return await Deno.resolveDns(url.hostname, type as 'A' | 'AAAA'); } catch { return []; }
    }))).flat();
    if (!addresses.length || !addresses.every(publicAddress)) throw new Error('Endpoint not public');
    // Domains are administrator-allowlisted. Never follow a redirect with a key.
    const upstream = await fetch(url, {method: 'POST', redirect: 'manual', headers: {
      'Content-Type': 'application/json', Authorization: `Bearer ${claim.api_key}`, 'X-Pingr-Update-Id': String(message),
    }, body: JSON.stringify(botUpdate(claim)), signal: AbortSignal.timeout(15000)});
    if (!upstream.ok) {await upstream.body?.cancel(); throw new Error('Bot failed');}
    const text = replyText(await boundedBody(upstream, 65536));
    await rpc('relay_finish', {p_message: message, p_text: text});
    return response(200, {ok: true});
  } catch {
    if (claimed && message != null) {try { await rpc('relay_fail', {p_message: message}); } catch { /* No private errors in logs. */ }}
    return response(502, {ok: false, error: 'Бот недоступен. Проверьте подключение в PingrFather.'});
  }
});

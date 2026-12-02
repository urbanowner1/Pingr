export const stickerIds = new Set(['cats_hello','cats_love','cats_laugh','cats_yes','cats_cry','cats_sleep']);
export function endpointUrl(value, allowed) {
  const u = new URL(value);
  const hosts = allowed.split(',').map(s => s.trim().toLowerCase()).filter(Boolean);
  if (u.protocol !== 'https:' || u.username || u.password || u.search || u.hash || (u.port && u.port !== '443') || !hosts.includes(u.hostname.toLowerCase()) || !/^[a-z0-9.-]+$/i.test(u.hostname) || !u.hostname.includes('.') || /^\d[\d.]*$/.test(u.hostname) || /(^|\.)(localhost|local|internal|test|invalid)$/.test(u.hostname)) throw new Error('Endpoint not allowed');
  return u;
}
export function publicAddress(ip) {
  if (ip.includes(':')) {
    // Accept only global-unicast IPv6. Reject mapped IPv4 and local ranges.
    return /^[23][0-9a-f]{0,3}:/i.test(ip) && !/^2001:(db8|0:|2:|10:|20:)/i.test(ip);
  }
  const parts = ip.split('.').map(Number);
  if (parts.length !== 4 || parts.some(p => !Number.isInteger(p) || p < 0 || p > 255)) return false;
  const [a,b] = parts;
  return !(a === 0 || a === 10 || a === 127 || a >= 224 || a === 169 && b === 254 || a === 172 && b >= 16 && b <= 31 || a === 192 && (b === 168 || b === 0) || a === 100 && b >= 64 && b <= 127 || a === 198 && (b === 18 || b === 19 || b === 51) || a === 203 && b === 0);
}
export function replyText(value) {
  if (value && typeof value.sticker === 'string' && stickerIds.has(value.sticker)) return `[pingr-sticker:v1:${value.sticker}]`;
  if (!value || typeof value.text !== 'string' || !value.text.trim() || Array.from(value.text).length > 20000) throw new Error('Invalid bot response');
  return value.text;
}
export function botUpdate(claim) {
  const match = /^\[pingr-sticker:v1:([a-z_]+)\]$/.exec(claim.text);
  return {version: 1, update_id: String(claim.message_id), chat: {id: claim.chat_id},
    user: {id: claim.user_id, username: claim.username},
    message: {id: claim.message_id, text: match ? '' : claim.text, sticker: match && stickerIds.has(match[1]) ? match[1] : null}};
}

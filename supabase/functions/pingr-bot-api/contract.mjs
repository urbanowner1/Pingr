export function parsePoll(body) {
  const offset = body.offset ?? 0, limit = body.limit ?? 100, timeout = body.timeout ?? 0;
  if (!Number.isSafeInteger(offset) || offset < 0 || !Number.isInteger(limit) || limit < 1 || limit > 100 || !Number.isInteger(timeout) || timeout < 0 || timeout > 25) throw new Error('Invalid polling parameters');
  return {offset, limit, timeout};
}
export function validToken(value) { return /^[0-9a-f]{64}$/.test(value); }
export function parseSend(body) {
  if (!Number.isSafeInteger(body.chat_id) || body.chat_id <= 0 || !/^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i.test(body.request_id ?? '') || body.reply_to_message_id != null && (!Number.isSafeInteger(body.reply_to_message_id) || body.reply_to_message_id <= 0)) throw new Error('Invalid send parameters');
  return {chat: body.chat_id, request: body.request_id, reply: body.reply_to_message_id ?? null};
}

"""Python 3.10+ example. Run behind an HTTPS reverse proxy in production."""
import hmac
import json
import os
import threading
from collections import OrderedDict
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

KEY = os.environ.get('PINGR_BOT_API_KEY', '')
if len(KEY) < 16 or not KEY.isascii():
    raise SystemExit('Set PINGR_BOT_API_KEY to the same 16+ character ASCII key as in PingrFather')
cache = OrderedDict()
lock = threading.Lock()


def respond(update):
    """Replace this function with your own logic. Never execute incoming text."""
    text = update.get('message', {}).get('text', '').strip()
    if text == '/start':
        return {'text': 'Привет! Я бот на Python. Напиши что-нибудь или /sticker.'}
    if text == '/sticker':
        return {'sticker': 'cats_hello'}
    if update.get('message', {}).get('sticker'):
        return {'text': 'Классный стикер!'}
    return {'text': ('Ты написал: ' + text)[:20000]}


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass  # Avoid recording keys, message text or request paths.

    def reply(self, status, value):
        body = json.dumps(value, ensure_ascii=False).encode('utf-8')
        self.send_response(status)
        self.send_header('Content-Type', 'application/json; charset=utf-8')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        if self.path != '/api/pingrbot':
            return self.reply(404, {'error': 'Not found'})
        supplied = self.headers.get('Authorization', '').encode('utf-8')
        if not hmac.compare_digest(supplied, ('Bearer ' + KEY).encode('utf-8')):
            return self.reply(401, {'error': 'Unauthorized'})
        try:
            length = int(self.headers.get('Content-Length', '0'))
            if not 0 < length <= 65536:
                return self.reply(413, {'error': 'Body too large'})
            self.connection.settimeout(15)
            update = json.loads(self.rfile.read(length))
            if update.get('version') != 1 or not isinstance(update.get('message'), dict):
                return self.reply(400, {'error': 'Invalid update'})
            update_id = str(update['update_id'])
            if update_id != self.headers.get('X-Pingr-Update-Id'):
                return self.reply(400, {'error': 'Invalid update id'})
            with lock:
                if update_id not in cache:
                    cache[update_id] = respond(update)
                    if len(cache) > 1000:
                        cache.popitem(last=False)
                answer = cache[update_id]
            return self.reply(200, answer)
        except (ValueError, KeyError, TypeError, TimeoutError):
            return self.reply(400, {'error': 'Invalid update'})


if __name__ == '__main__':
    server = ThreadingHTTPServer(('0.0.0.0', int(os.environ.get('PORT', '8000'))), Handler)
    print('Pingr Python bot listening on port', server.server_port, flush=True)
    server.serve_forever()

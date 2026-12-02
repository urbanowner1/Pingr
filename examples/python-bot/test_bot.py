import importlib.util
import json
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

spec = importlib.util.spec_from_file_location('pingr_example', Path(__file__).with_name('bot.py'))
bot = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bot)
TOKEN = 'a' * 64


class FakeAPI(BaseHTTPRequestHandler):
    calls = []
    def log_message(self, *_):
        pass
    def do_POST(self):
        value = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
        self.calls.append((self.path, value))
        if self.headers.get('Authorization') != 'Bearer ' + TOKEN:
            self.send_response(401)
            self.end_headers()
            return
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.end_headers()
        self.wfile.write(json.dumps({'ok': True, 'result': {'id': 8, 'username': 'testbot'} if self.path.endswith('getMe') else []}).encode())


class ProtocolTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = ThreadingHTTPServer(('127.0.0.1', 0), FakeAPI)
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()
        cls.url = f'http://127.0.0.1:{cls.server.server_port}/functions/v1/pingr-bot-api'
    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()
        cls.thread.join(timeout=3)
    def test_authentication(self):
        api = bot.BotAPI(self.url, 'b' * 64, allow_local_test=True)
        with self.assertRaises(bot.BotAPIError) as error:
            api.request('getMe')
        self.assertEqual(error.exception.status, 401)
        with self.assertRaises(ValueError):
            bot.BotAPI(self.url, TOKEN)
    def test_poll_and_idempotent_reply(self):
        api = bot.BotAPI(self.url, TOKEN, allow_local_test=True)
        self.assertEqual(api.request('getMe')['username'], 'testbot')
        self.assertEqual(api.updates(10, timeout=0), [])
        update = {'update_id': '15', 'chat': {'id': 5}, 'message': {'id': 15, 'text': '/start'}}
        api.answer(update, {'text': 'hello'})
        api.answer(update, {'text': 'hello'})
        last, previous = FakeAPI.calls[-1], FakeAPI.calls[-2]
        self.assertEqual(last[1]['request_id'], previous[1]['request_id'])
        self.assertNotIn(TOKEN, json.dumps(last))
    def test_sticker(self):
        self.assertEqual(bot.respond({'message': {'text': '/sticker'}}), {'sticker': 'cats_hello'})


if __name__ == '__main__':
    unittest.main()

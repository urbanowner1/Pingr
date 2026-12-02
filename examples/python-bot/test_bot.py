import importlib.util
import json
import os
import threading
import unittest
import urllib.error
import urllib.request
from pathlib import Path

os.environ['PINGR_BOT_API_KEY'] = 'example-test-key-not-a-secret'
spec = importlib.util.spec_from_file_location('pingr_example', Path(__file__).with_name('bot.py'))
bot = importlib.util.module_from_spec(spec)
spec.loader.exec_module(bot)


class ProtocolTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.server = bot.ThreadingHTTPServer(('127.0.0.1', 0), bot.Handler)
        cls.thread = threading.Thread(target=cls.server.serve_forever, daemon=True)
        cls.thread.start()
        cls.url = f'http://127.0.0.1:{cls.server.server_port}/api/pingrbot'

    @classmethod
    def tearDownClass(cls):
        cls.server.shutdown()
        cls.server.server_close()
        cls.thread.join(timeout=3)

    def request(self, text='/start', key=bot.KEY, update='1', path=''):
        body = json.dumps({'version': 1, 'update_id': update, 'message': {'text': text}}).encode()
        req = urllib.request.Request(self.url + path, data=body, headers={
            'Authorization': 'Bearer ' + key, 'X-Pingr-Update-Id': update,
            'Content-Type': 'application/json'})
        try:
            with urllib.request.urlopen(req, timeout=3) as reply:
                return reply.status, json.load(reply)
        except urllib.error.HTTPError as error:
            return error.code, json.load(error)

    def test_authentication(self):
        self.assertEqual(self.request(key='wrong')[0], 401)
        self.assertEqual(self.request(path='/wrong')[0], 404)

    def test_text_and_idempotence(self):
        status, first = self.request(update='2')
        self.assertEqual(status, 200)
        self.assertIn('text', first)
        self.assertEqual(self.request(text='different text', update='2')[1], first)

    def test_sticker(self):
        self.assertEqual(self.request(text='/sticker', update='3')[1], {'sticker': 'cats_hello'})


if __name__ == '__main__':
    unittest.main()

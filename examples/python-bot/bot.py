"""Pingr polling bot, Python 3.10+. No web server or third-party packages."""
import json
import os
import re
import time
import uuid
from pathlib import Path
from urllib.error import HTTPError, URLError
from urllib.parse import urlparse
from urllib.request import HTTPRedirectHandler, Request, build_opener


class BotAPIError(Exception):
    def __init__(self, status):
        self.status = status
        super().__init__('Pingr Bot API request failed')


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None  # Never forward a bearer token to a redirected host.


class BotAPI:
    def __init__(self, url, token, *, allow_local_test=False):
        parsed = urlparse(url)
        local_test = allow_local_test and parsed.scheme == 'http' and parsed.hostname == '127.0.0.1'
        if not (parsed.scheme == 'https' or local_test) or not parsed.hostname or parsed.username or parsed.password or parsed.query or parsed.fragment:
            raise ValueError('Use the URL issued by PingrFather')
        if not re.fullmatch(r'[0-9a-f]{64}', token):
            raise ValueError('Use the 64-character token issued by PingrFather')
        self.url = url.rstrip('/')
        self.token = token
        self.opener = build_opener(NoRedirect())

    def request(self, method, body=None):
        if method not in ('getMe', 'getUpdates', 'sendMessage'):
            raise ValueError('Unknown method')
        req = Request(self.url + '/' + method, data=json.dumps(body or {}, ensure_ascii=False).encode(), headers={
            'Content-Type': 'application/json', 'Authorization': 'Bearer ' + self.token})
        try:
            with self.opener.open(req, timeout=45) as reply:
                raw = reply.read(16 * 1024 * 1024 + 1)
                if len(raw) > 16 * 1024 * 1024:
                    raise BotAPIError(502)
                value = json.loads(raw)
                if value.get('ok') is not True:
                    raise BotAPIError(502)
                return value['result']
        except HTTPError as error:
            raise BotAPIError(error.code) from None
        except (URLError, TimeoutError, ValueError, KeyError):
            raise BotAPIError(503) from None

    def updates(self, offset, timeout=20):
        return self.request('getUpdates', {'offset': offset, 'limit': 100, 'timeout': timeout})

    def answer(self, update, value):
        # Same incoming update always uses the same request_id, even after restart.
        request_id = str(uuid.uuid5(uuid.NAMESPACE_URL, 'pingr:reply:' + str(update['update_id'])))
        return self.request('sendMessage', {
            'chat_id': update['chat']['id'], 'reply_to_message_id': update['message']['id'],
            'request_id': request_id, **value,
        })


def respond(update):
    """Replace this function with your own logic. Never execute incoming text."""
    message = update.get('message', {})
    text = message.get('text', '').strip()
    if text == '/start':
        return {'text': 'Привет! Я бот на Python, подключённый к Pingr Bot API.'}
    if text == '/sticker':
        return {'sticker': 'cats_hello'}
    if message.get('sticker'):
        return {'text': 'Классный стикер!'}
    return {'text': ('Ты написал: ' + text)[:20000]}


def run():
    api = BotAPI(os.environ.get('PINGR_BOT_URL', ''), os.environ.get('PINGR_BOT_TOKEN', ''))
    me = api.request('getMe')
    state = Path(os.environ.get('PINGR_BOT_STATE', f'.pingr-bot-{me["id"]}-offset.json'))
    offset = 0
    if state.exists():
        offset = int(json.loads(state.read_text())['offset'])
    print(f'Бот @{me["username"]} запущен. Для остановки нажми Ctrl+C.', flush=True)
    while True:
        try:
            for update in api.updates(offset):
                answer = respond(update)
                if answer is not None:
                    api.answer(update, answer)
                offset = int(update['update_id']) + 1
                temporary = state.with_suffix(state.suffix + '.tmp')
                temporary.write_text(json.dumps({'offset': offset}))
                temporary.replace(state)
        except BotAPIError as error:
            if error.status in (401, 403):
                raise SystemExit('Токен недействителен, бот выключен или диалог недоступен. Проверь PingrFather.') from None
            if error.status in (400, 404, 413):
                raise SystemExit('Проверь URL Pingr Bot API и формат ответа в respond(update).') from None
            print('Связь с Pingr временно недоступна. Повтор через 3 секунды.', flush=True)
            time.sleep(3)


if __name__ == '__main__':
    try:
        run()
    except KeyboardInterrupt:
        print('\nБот остановлен.')
    except ValueError as error:
        raise SystemExit(str(error)) from None
    except BotAPIError:
        raise SystemExit('Не удалось подключиться. Проверь URL, токен и настройку Bot API на сервере Pingr.') from None

import unittest
from bot import respond


def update(text, number=12):
    return {'update_id': str(number), 'message': {'text': text}}


class RandomBotTests(unittest.TestCase):
    def test_retries_produce_the_same_response(self):
        for command in ['/dice', '/coin', '/number', '/sticker', 'hello']:
            self.assertEqual(respond(update(command)), respond(update(command)))

    def test_commands_and_ranges(self):
        stickers = set()
        for number in range(100):
            dice = int(respond(update('/dice', number))['text'].split()[-1])
            self.assertIn(dice, range(1, 7))
            value = int(respond(update('/number', number))['text'].split()[-1])
            self.assertIn(value, range(1, 101))
            stickers.add(respond(update('/sticker', number))['sticker'])
        self.assertEqual(len(stickers), 6)
        self.assertIn('/dice', respond(update('/start'))['text'])
        self.assertTrue(respond(update('any text'))['text'])


if __name__ == '__main__':
    unittest.main()

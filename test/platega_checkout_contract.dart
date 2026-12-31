// Offline contract test: dart --disable-analytics test/platega_checkout_contract.dart
// Does not use Flutter, the network, merchant credentials, or an account.
import '../lib/data/platega_checkout.dart';

void main() {
  int assertions = 0;
  void expect(bool ok, String label) {
    if (!ok) throw StateError(label);
    assertions++;
  }

  void rejects(void Function() fn, String label) {
    try {
      fn();
    } on FormatException {
      assertions++;
      return;
    }
    throw StateError(label);
  }

  for (final amount in [1, 21, 10000]) {
    final x = CubeOrder.custom(amount);
    expect(
      x.body.length == 1 && x.body['amount_rub'] == amount,
      'custom order',
    );
    expect(x.kopecks == amount * 100 && x.stars == amount, 'custom quote');
  }
  for (final bad in [-1, 0, 10001]) {
    rejects(() => CubeOrder.custom(bad), 'custom range');
  }
  final x = CubeOrder.pack('aurora', 125, 10000);
  expect(x.body.length == 1 && x.body['pack_id'] == 'aurora', 'pack: ID only');
  expect(x.stars == 125, 'bonus cubes in summary');
  final ok = <String, Object?>{
    'payment_id': 9,
    'checkout_url': 'https://merchant-form.example/go?tx=9#bank',
    'amount_rub': '100.0000000',
    'stars': 125,
  };
  final intent = CubeCheckout.fromReply(ok, x);
  expect(
    intent.id == 9 &&
        intent.url.query == 'tx=9' &&
        intent.url.fragment == 'bank',
    'unchanged dynamic URL',
  );
  for (final url in [
    'http://pay.example/go',
    'https://foo.local',
    'https://127.0.0.1/p',
    'https://[::1]/p',
    'https://localhost/p',
    'https://pay.example:8080/p',
    '//pay.example/p',
    '/payment/9',
    'javascript:alert(1)',
    'https://user@pay.example/',
    'https://pay.example\\@phishing.example/',
    'https://pay.example /',
    'https://pay.example\n',
    'https://pay.localhost/p',
  ]) {
    rejects(
      () => CubeCheckout.fromReply({...ok, 'checkout_url': url}, x),
      'bad URL $url',
    );
  }
  for (final override in [
    {'payment_id': -1},
    {'payment_id': '9'},
    {'stars': 120},
    {'amount_rub': '100.09'},
    {'amount_rub': -100},
    {'amount_rub': 'NaN'},
    {'checkout_url': null},
  ]) {
    rejects(() => CubeCheckout.fromReply({...ok, ...override}, x), 'bad quote');
  }
  expect(
    CubePayment.parse({
          'id': 9,
          'amount_rub': 100,
          'stars': 125,
          'status': 'succeeded',
        })?.label ==
        'Оплачено, кубки начислены',
    'server confirmation',
  );
  expect(
    CubePayment.parse({
          'id': 9,
          'amount_rub': 100,
          'stars': 125,
          'status': 'waiting',
        })?.label ==
        'Ожидает подтверждения',
    'not credited before server',
  );
  expect(CubePayment.parse({'id': 9}) == null, 'invalid history row');
  expect(formatKopecks(109) == '1,09 ₽', 'fractional display');
  for (final status in ['succeeded','failed','review','canceled','refunded','expired']) {
    expect(CubePayment(1,1,100,status).isFinal, 'terminal status stops polling');
  }
  for (final status in ['pending','waiting','creating','unknown']) {
    expect(!CubePayment(1,1,100,status).isFinal, 'unfinished status keeps polling');
  }
  print('Checkout contract: $assertions checks passed (offline).');
}

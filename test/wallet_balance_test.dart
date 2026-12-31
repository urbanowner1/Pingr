import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/cloud_store.dart';
import 'package:pingr/data/wallet.dart';
import 'package:pingr/data/wallet_controller.dart';

void main() {
  test('Wallet rejects unknown amounts instead of silently turning them into zero', () {
    for (final data in [
      <String, Object?>{},
      {'stars': null, 'coins': 17},
      {'stars': 'broken', 'coins': 17},
      {'stars': 0.5, 'coins': 17},
      {'stars': -1, 'coins': 17},
    ]) {
      expect(() => Wallet.from(data), throwsFormatException);
    }
    final wallet = Wallet.from({'coins': '17', 'stars': 1});
    expect(wallet.stars, 1);
    expect(wallet.coins, 17);
    expect(Wallet.from({'coins': 17, 'stars': 0}).stars, 0);
  });

  test('Confirmed payment with failed wallet RPC displays unknown, then actual balance, then last known', () async {
    final dir = await Directory.systemTemp.createTemp('pingr-wallet-balance-');
    addTearDown(() => dir.delete(recursive: true));
    bool unavailable = true;
    Object walletResponse = {'coins': 17, 'stars': 1, 'premium': false};
    final calls = <String>[];
    CloudReply reply(Object value, {int status = 200}) =>
        CloudReply(status, utf8.encode(jsonEncode(value)));
    final store = CloudStore(
      const CloudConfig('https://pingr.example', 'public-example'),
      dir,
      transport: (method, uri, headers, bytes) async {
        final path = uri.path;
        if (path == '/auth/v1/token') {
          return reply({
            'access_token': 'user-token',
            'refresh_token': 'refresh-token',
            'expires_in': 3600,
            'user': {
              'id': '00000000-0000-4000-8000-000000000001',
              'email': 'alice@example.org',
            },
          });
        }
        expect(headers['Authorization'], 'Bearer user-token');
        if (path == '/rest/v1/rpc/pingr_me') {
          return reply({'id': 1, 'username': 'alice', 'display_name': 'Alice',
            'avatar_path': 'preset/0', 'email': 'alice@example.org'});
        }
        calls.add(path);
        if (path.endsWith('/pingr_wallet')) {
          if (unavailable) {
            return reply({'code': '0A000', 'message': 'INSERT is not allowed in a non-volatile function'}, status: 400);
          }
          return reply(walletResponse);
        }
        if (path.endsWith('/pingr_payments')) {
          return reply([{'id': 6, 'stars': 1, 'amount_rub': 1,
            'status': 'succeeded'}]);
        }
        if (path.endsWith('/pingr_wallet_history')) {
          return reply([{'id': 1, 'currency': 'stars', 'delta': 1,
            'reason': 'payment'}]);
        }
        if (['pingr_star_packs', 'pingr_inventory', 'pingr_shop']
            .any((name) => path.endsWith('/$name'))) return reply([]);
        fail('Unexpected transport path $path');
      },
    );
    await store.login('alice@example.org', 'test-password');
    final controller = WalletController(store);
    addTearDown(controller.dispose);

    await controller.refresh();
    expect(controller.payments.single.status, 'succeeded');
    expect(controller.hasBalance, isFalse);
    expect(controller.balanceNeedsSync, isTrue);
    expect(controller.purchasedBalanceText, 'Баланс недоступен');
    expect(calls.indexWhere((p) => p.endsWith('/pingr_payments')),
        lessThan(calls.indexWhere((p) => p.endsWith('/pingr_wallet'))));

    unavailable = false;
    final result = await controller.refreshPaymentState();
    expect(result.balance, 1);
    expect(controller.wallet.stars, 1);
    expect(controller.wallet.coins, 17);
    expect(controller.hasBalance, isTrue);
    expect(controller.balanceNeedsSync, isFalse);
    expect(controller.purchasedBalanceText, 'Баланс: 1 кубков');

    walletResponse = {'coins': 17}; // malformed reply cannot become zero
    await expectLater(controller.refreshPaymentState(), throwsFormatException);
    expect(controller.wallet.stars, 1);
    expect(controller.balanceNeedsSync, isTrue);
    expect(controller.purchasedBalanceText, 'Последний баланс: 1 кубков');
    expect(calls.any((p) => p.contains('/functions/')), isFalse);
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:pingr/data/cloud_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/data/platega_checkout.dart';
import 'package:pingr/ui/cube_checkout_dialog.dart';
import 'platega_checkout_contract.dart' as contract;

void main() {
  test('offline payment contract', contract.main);

  test(
    'only authenticated Pingr can create an order and inspect its history',
    () async {
      final dir = await Directory.systemTemp.createTemp('pingr_checkout_test_');
      addTearDown(() => dir.delete(recursive: true));
      var creations = 0;
      var histories = 0;
      CloudReply response(Object value) =>
          CloudReply(200, utf8.encode(jsonEncode(value)));
      final store = CloudStore(
        const CloudConfig('https://pingr.example', 'public-example'),
        dir,
        transport: (method, uri, headers, bytes) async {
          expect(uri.host, 'pingr.example');
          expect(method, 'POST');
          final data = jsonDecode(utf8.decode(bytes!));
          if (uri.path == '/auth/v1/token') {
            return response({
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
          if (uri.path == '/rest/v1/rpc/pingr_me')
            return response({
              'id': 1,
              'username': 'alice',
              'display_name': 'Alice',
              'avatar_path': 'preset/0',
              'email': 'alice@example.org',
            });
          if (uri.path == '/functions/v1/platega-pay') {
            creations++;
            expect(
              data,
              creations == 1 ? {'pack_id': 'pack'} : {'amount_rub': 21},
            );
            return response({
              'payment_id': creations,
              'checkout_url': 'https://cash-form.example/payment/5',
              'stars': creations == 1 ? 125 : 21,
              'amount_rub': creations == 1 ? 100 : 21,
            });
          }
          if (uri.path == '/rest/v1/rpc/pingr_payments') {
            expect(data, {'p_limit': 50});
            histories++;
            return response([
              {'id': 2, 'stars': 21, 'amount_rub': 21, 'status': 'succeeded'},
            ]);
          }
          fail('Unexpected transport path ${uri.path}');
        },
      );
      final order = CubeOrder.pack('pack', 125, 10000);
      await expectLater(
        store.createCubeCheckout(1, order),
        throwsFormatException,
      );
      final user = await store.login('alice@example.org', 'test-password');
      await expectLater(
        store.createCubeCheckout(user.id + 1, order),
        throwsFormatException,
      );
      expect((await store.createCubeCheckout(user.id, order)).id, 1);
      expect(
        (await store.createCubeCheckout(user.id, CubeOrder.custom(21))).id,
        2,
      );
      expect((await store.cubePayments(user.id)).single.status, 'succeeded');
      expect((creations, histories), (2, 1));
    },
  );

  testWidgets('automatic payment checks, no automatic charge, stops on confirmation', (
    tester,
  ) async {
    final order = CubeOrder.custom(1);
    var creates = 0, opens = 0, checks = 0;
    var status = 'pending';
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              child: const Text('Выбрать'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => CubeCheckoutDialog(
                  username: 'alice',
                  order: order,
                  documents: const Text('Правила'),
                  create: () async {
                    creates++;
                    return CubeCheckout.fromReply({
                      'payment_id': 5,
                      'amount_rub': 1,
                      'stars': 1,
                      'checkout_url': 'https://cash-form.example/payment/5',
                    }, order);
                  },
                  open: (url, _) async {
                    expect(url.host, 'cash-form.example');
                    opens++;
                    return true;
                  },
                  check: (id) async {
                    expect(id, 5);
                    checks++;
                    return (
                      balance: status == 'succeeded' ? 8 : 7,
                      payment: CubePayment(5, 1, 100, status),
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Выбрать'));
    await tester.pumpAndSettle();
    expect(find.text('Получатель: @alice'), findsOneWidget);
    expect((creates, opens, checks), (0, 0, 0));
    await tester.ensureVisible(find.text('Создать счёт'));
    await tester.tap(find.text('Создать счёт'));
    await tester.pumpAndSettle();
    await tester.pump();
    expect((creates, opens, checks), (1, 0, 1));
    expect(find.text('Создать счёт'), findsNothing);
    expect(find.text('Проверить оплату'), findsNothing);
    expect(find.text('Ожидает подтверждения'), findsOneWidget);
    expect(find.text('Баланс на сервере: 7 кубков'), findsOneWidget);
    await tester.ensureVisible(find.text('Перейти к оплате'));
    await tester.tap(find.text('Перейти к оплате'));
    await tester.pumpAndSettle();
    expect((creates, opens, checks), (1, 1, 1));
    expect(find.text('Оплачено, кубки начислены'), findsNothing);
    status = 'succeeded';
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('Оплачено, кубки начислены'), findsOneWidget);
    expect(find.text('Баланс на сервере: 8 кубков'), findsOneWidget);
    expect(find.text('Перейти к оплате'), findsNothing);
    await tester.pump(const Duration(seconds: 20));
    expect((creates, opens, checks), (1, 1, 2));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('slow or failed status requests never overlap and resume checks on return', (tester) async {
    final order = CubeOrder.custom(1);
    var checks = 0;
    var signedIn = true;
    final delayed = Completer<CubeCheck>();
    await tester.pumpWidget(MaterialApp(home: Scaffold(
      body: CubeCheckoutDialog(
        username: 'alice',
        order: order,
        documents: const Text('Правила'),
        canCheck: () => signedIn,
        create: () async => CubeCheckout.fromReply({
          'payment_id': 1,
          'stars': 1,
          'amount_rub': 1,
          'checkout_url': 'https://cash-form.example/payment/1',
        }, order),
        check: (_) {
          checks++;
          if (checks == 1) return delayed.future;
          return Future.value((balance: 7, payment: CubePayment(1, 1, 100, 'pending')));
        },
      ),
    )));
    await tester.ensureVisible(find.text('Создать счёт'));
    await tester.tap(find.text('Создать счёт'));
    await tester.pumpAndSettle();
    await tester.pump();
    expect(checks, 1);
    await tester.pump(const Duration(seconds: 15));
    expect(checks, 1);
    delayed.completeError(StateError('temporary network error'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Продолжаем проверку автоматически'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(checks, 2);
    expect(find.text('Баланс на сервере: 7 кубков'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 15));
    expect(checks, 2);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(checks, 3);
    signedIn = false;
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(checks, 3);
    expect(find.textContaining('Аккаунт изменился'), findsOneWidget);
    await tester.pump(const Duration(seconds: 20));
    expect(checks, 3);
    await tester.pumpWidget(const SizedBox());
  });
}

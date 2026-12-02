import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/ui/server_setup.dart';

void main() {
  testWidgets(
    'Missing call schema offers bundled SQL without an administrator key',
    (tester) async {
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData')
            copied = call.arguments['text'] as String;
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () =>
                    showCallServerSetup(context, 'https://example.supabase.co'),
                child: const Text('Call'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Call'));
      await tester.pumpAndSettle();
      expect(find.text('Сервер ещё не готов к звонкам'), findsOneWidget);
      expect(find.text('Открыть SQL Editor'), findsOneWidget);
      await tester.tap(find.text('Скопировать SQL'));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      expect(copied, contains('public.pingr_call_start'));
      expect(copied, contains("notify pgrst,'reload schema'"));
      await tester.tap(find.text('Закрыть'));
      await tester.pumpAndSettle();
      expect(find.text('Сервер ещё не готов к звонкам'), findsNothing);
    },
  );
}

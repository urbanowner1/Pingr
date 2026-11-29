import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pingr/ui/emoji.dart';

void main() {
  testWidgets(
    'Apple emoji in the composer preserves Unicode text, selection, copy and IME ranges',
    (tester) async {
      final controller = EmojiEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: EmojiInput(
              controller: controller,
              builder: (key) =>
                  TextField(key: key, controller: controller, maxLines: 5),
            ),
          ),
        ),
      );
      const text = 'Hello 👍🏽🤫❤️👨‍👩‍👧‍👦\nsecond line';
      await tester.enterText(find.byType(TextField), text);
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)),
        );
        await tester.pump(const Duration(milliseconds: 20));
      }
      final state = tester.state<EditableTextState>(find.byType(EditableText));
      expect(state.renderEditable.foregroundPainter, isNotNull);
      expect(controller.text, text);
      expect(controller.selection.extentOffset, text.length);
      expect(
        controller
            .buildTextSpan(
              context: tester.element(find.byType(TextField)),
              withComposing: true,
            )
            .toPlainText(),
        text,
      );
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData')
            copied = (call.arguments as Map)['text'] as String;
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      controller.selection = TextSelection(
        baseOffset: 0,
        extentOffset: text.length,
      );
      await tester.pump();
      state.copySelection(SelectionChangedCause.toolbar);
      await tester.pump();
      expect(copied, text);
      controller.value = const TextEditingValue(
        text: 'pre 🤫',
        selection: TextSelection.collapsed(offset: 6),
        composing: TextRange(start: 4, end: 6),
      );
      await tester.pump();
      expect(controller.value.composing, const TextRange(start: 4, end: 6));
      expect(
        controller
            .buildTextSpan(
              context: tester.element(find.byType(TextField)),
              withComposing: true,
            )
            .toPlainText(),
        'pre 🤫',
      );
      expect(tester.takeException(), isNull);
    },
  );
}

import 'dart:io';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../data/calls.dart';
import 'shared.dart';

class CallOverlay extends StatelessWidget {
  final CallController call;
  const CallOverlay({super.key, required this.call});
  @override
  Widget build(BuildContext context) => Overlay.wrap(
    child: AnimatedBuilder(
      animation: call,
      builder: (context, _) {
        final duration = call.connectedAt == null
            ? 0
            : DateTime.now().difference(call.connectedAt!).inSeconds;
        final status = switch (call.state) {
          'ringing' => 'Входящий звонок',
          'calling' => 'Вызов…',
          'preparing' => 'Подготовка микрофона…',
          'connecting' => 'Соединение…',
          _ =>
            '${duration ~/ 60}:${(duration % 60).toString().padLeft(2, '0')}',
        };
        Future<void> act(Future<void> Function() f) async {
          try {
            await f();
          } catch (e) {
            if (context.mounted && call.error.isEmpty) report(context, e);
          }
        }

        return Material(
          color: Theme.of(context).colorScheme.surface,
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 460),
                  child: Padding(
                    padding: const EdgeInsets.all(28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircleAvatar(
                          radius: 58,
                          child: Icon(CupertinoIcons.phone, size: 48),
                        ),
                        const SizedBox(height: 24),
                        Text(
                          'Голосовой звонок Pingr',
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        const SizedBox(height: 12),
                        Text(status),
                        const SizedBox(height: 36),
                        if (call.ringing)
                          Wrap(
                            spacing: 24,
                            children: [
                              FilledButton.icon(
                                onPressed: call.busy
                                    ? null
                                    : () => act(call.accept),
                                icon: const Icon(CupertinoIcons.phone),
                                label: const Text('Принять'),
                              ),
                              FilledButton.tonalIcon(
                                onPressed: () =>
                                    act(() => call.end(decline: true)),
                                icon: const Icon(CupertinoIcons.phone_down),
                                label: const Text('Отклонить'),
                              ),
                            ],
                          )
                        else
                          Wrap(
                            spacing: 16,
                            runSpacing: 12,
                            alignment: WrapAlignment.center,
                            children: [
                              IconButton.filledTonal(
                                tooltip: call.muted
                                    ? 'Включить микрофон'
                                    : 'Выключить микрофон',
                                onPressed: call.busy ? null : call.toggleMute,
                                icon: Icon(
                                  call.muted
                                      ? CupertinoIcons.mic_off
                                      : CupertinoIcons.mic,
                                ),
                              ),
                              if (!kIsWeb && Platform.isAndroid)
                                IconButton.filledTonal(
                                  tooltip: 'Динамик',
                                  onPressed: call.busy
                                      ? null
                                      : () => act(call.toggleSpeaker),
                                  icon: Icon(
                                    call.speaker
                                        ? CupertinoIcons.speaker_3
                                        : CupertinoIcons.speaker_1,
                                  ),
                                ),
                              IconButton.filled(
                                tooltip: 'Завершить звонок',
                                style: IconButton.styleFrom(
                                  backgroundColor: Colors.red,
                                ),
                                onPressed: () => act(call.end),
                                icon: const Icon(CupertinoIcons.phone_down),
                              ),
                            ],
                          ),
                        const SizedBox(height: 20),
                        const Text(
                          'При сложном NAT настройте TURN в разделе «Устройство и связь».',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    ),
  );
}

import '../data/media_filename.dart';
import 'dart:io';
import '../data/cloud_store.dart';
import '../data/chat_store.dart';
import '../data/nonce.dart';
import '../data/device_runtime.dart';
import 'chat_wallpaper.dart';
import 'message_selection.dart';
import '../data/stickers.dart';
import 'stickers.dart';
import 'server_setup.dart';
import 'dart:math' as math;
import 'package:record/record.dart';
import 'package:desktop_drop/desktop_drop.dart';
import 'media.dart';
import 'dart:async';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import '../data/i18n.dart';
import '../data/models.dart';
import '../data/polls.dart';
import '../data/session.dart';
import 'shared.dart';
import 'profile_badge.dart';
import 'bot_buttons.dart';
import 'motion.dart';
import 'chat_surface.dart';
import 'poll_card.dart';

class DialogScreen extends StatefulWidget {
  final Chat chat;
  final User? peer;
  final bool embedded;
  final Future<void> Function()? onChanged;
  const DialogScreen({
    super.key,
    required this.chat,
    this.peer,
    this.embedded = false,
    this.onChanged,
  });
  @override
  State<DialogScreen> createState() => _DialogState();
}

class _DialogState extends State<DialogScreen> with WidgetsBindingObserver {
  final selection = <int>{};
  bool batchBusy = false, selecting = false;
  /// Pending callback presses, keyed as `messageId:callbackData` so each
  /// button can show its own spinner while the bot request is in flight.
  final callbackBusy = <String>{};
  final botStarted = <int>{};
  DateTime? dateFilter;
  String? scheduleSignature, scheduleNonce;
  final recordClock = Stopwatch();
  bool recordPaused = false;
  Timer? polling, recordTimer;
  AudioRecorder? recorder;
  late ChatStore draftStore;
  bool recording = false, recordBusy = false, dropping = false;
  String? recordedPath;
  DateTime? recordStarted;
  int recordSeconds = 0;
  final recordBars = <double>[];
  StreamSubscription<Amplitude>? amplitude;
  Message? editing;
  String beforeEdit = '';
  List<Message> pins = [];
  bool pinsAvailable = true;
  double paneWidth = 600;
  bool searching = false, showJump = false;
  String messageQuery = '';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    focus.onKeyEvent = (node, event) {
      if (ready &&
          event is KeyDownEvent &&
          event.logicalKey == LogicalKeyboardKey.enter &&
          s.appearance.sendOnEnter &&
          (input.value.composing.isCollapsed ||
              !input.value.composing.isValid) &&
          !HardwareKeyboard.instance.isShiftPressed) {
        send();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    };
    scroll.addListener(() {
      final next = scroll.hasClients && scroll.offset > 240;
      if (mounted && next != showJump) setState(() => showJump = next);
    });
  }

  bool pollingBusy = false, olderBusy = false, hasOlder = false;
  final input = EmojiEditingController(),
      focus = FocusNode(),
      scroll = ScrollController();
  late Session s;
  late int actor;
  PollController? polls;
  bool ready = false, sending = false, loading = true;
  Object? error;
  Message? reply;
  String? attachment;
  List<Message> rows = [];
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!ready) {
      ready = true;
      s = Scope.of(context);
      actor = s.active!.id;
      draftStore = s.store;
      s.openedChat = widget.chat.id;
      final store = s.store;
      if (store is CloudStore) {
        polls = PollController(store, onMessage: (_, __) => unawaited(reload()))
          ..addListener(_onPollsChanged);
        unawaited(polls!.load(widget.chat.id));
      }
      Future.microtask(() async {
        if (!mounted) return;
        await s.markUnread(widget.chat.id, false);
        await servicesOf(s)?.notifications.cancelChat(actor, widget.chat.id);
      });
      final voice = s.option('voiceDraft-${widget.chat.id}', '');
      if (voice.isNotEmpty && File(voice).existsSync()) {
        recordedPath = voice;
        attachment = voice;
      }
      input.text = s.draft(actor, widget.chat.id);
      reload();
      if (s.store.isCloud)
        polling = Timer.periodic(const Duration(seconds: 3), (_) async {
          if (pollingBusy ||
              !mounted ||
              !s.foreground ||
              ModalRoute.of(context)?.isCurrent == false)
            return;
          pollingBusy = true;
          try {
            await reload();
          } finally {
            pollingBusy = false;
          }
        });
    } else if (attachment == null && !recording && !sending) {
      final draft = s.option('voiceDraft-${widget.chat.id}', '');
      if (draft.isNotEmpty && File(draft).existsSync()) {
        recordedPath = draft;
        attachment = draft;
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused && recording && !recordBusy)
      unawaited(toggleRecording());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    polling?.cancel();
    polls?.removeListener(_onPollsChanged);
    polls?.dispose();
    polls = null;
    recordTimer?.cancel();
    amplitude?.cancel();
    if (ready && s.openedChat == widget.chat.id) s.openedChat = null;
    final currentRecorder = recorder;
    if (recording && currentRecorder != null) {
      unawaited(
        currentRecorder
            .stop()
            .then((file) async {
              if (file != null)
                await s.saveVoiceDraft(actor, widget.chat.id, file, draftStore);
            })
            .whenComplete(currentRecorder.dispose),
      );
    } else {
      currentRecorder?.dispose();
    }
    input.dispose();
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  void _onPollsChanged() {
    if (!mounted) return;
    unawaited(reload());
  }

  Future<void> reload() async {
    try {
      final next = await s.store.messages(widget.chat.id, actor);
      var lastPage = next;
      final oldest = rows.isEmpty ? null : rows.last.id;
      while (s.store.pagedHistory &&
          lastPage.length == 200 &&
          oldest != null &&
          lastPage.last.id > oldest) {
        lastPage = await s.store.olderMessages(
          widget.chat.id,
          actor,
          lastPage.last.id,
        );
        next.addAll(lastPage);
      }
      if (pinsAvailable) {
        try {
          pins = await s.store.pinnedMessages(widget.chat.id, actor);
        } on FormatException {
          pinsAvailable = false;
        }
      }
      if (mounted)
        setState(() {
          rows = next;
          selection.removeWhere(
            (id) => !rows.any((m) => m.id == id && !m.deleted && !m.hidden),
          );
          hasOlder = s.store.pagedHistory && lastPage.length == 200;
          loading = false;
          error = null;
        });
      if (mounted) await widget.onChanged?.call();
    } catch (e) {
      if (mounted)
        setState(() {
          error = e;
          loading = false;
        });
    }
  }

  Future<void> older() async {
    if (olderBusy || rows.isEmpty) return;
    setState(() => olderBusy = true);
    try {
      final more = await s.store.olderMessages(
        widget.chat.id,
        actor,
        rows.last.id,
      );
      if (mounted)
        setState(() {
          final merged = {
            for (final m in rows) m.id: m,
            for (final m in more) m.id: m,
          };
          rows = merged.values.toList()..sort((a, b) => b.id.compareTo(a.id));
          hasOlder = more.length == 200;
        });
    } catch (e) {
      if (mounted) report(context, e);
    } finally {
      if (mounted) setState(() => olderBusy = false);
    }
  }

  Future<void> send() async {
    if (recording ||
        recordBusy ||
        sending ||
        (input.text.trim().isEmpty && attachment == null && editing == null))
      return;
    setState(() => sending = true);
    try {
      if (editing != null) {
        await s.store.editMessage(
          widget.chat.id,
          actor,
          editing!.id,
          input.text,
        );
      } else {
        await s.store.send(
          widget.chat.id,
          actor,
          input.text,
          source: attachment,
          reply: reply?.id,
        );
      }
      if (editing == null && attachment != null && attachment == recordedPath) {
        await s.saveVoiceDraft(actor, widget.chat.id, '', draftStore);
      }
      final restore = editing != null ? beforeEdit : '';
      s.edit(actor, widget.chat.id, restore);
      if (Platform.isAndroid && s.appearance.haptics)
        await HapticFeedback.lightImpact();
      if (!mounted) return;
      input.text = restore;
      setState(() {
        editing = null;
        attachment = null;
        reply = null;
      });
      await reload();
      if (scroll.hasClients) scroll.jumpTo(0);
    } catch (e) {
      if (mounted) report(context, e);
    } finally {
      if (mounted) {
        setState(() => sending = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
          final other = FocusManager.instance.primaryFocus;
          if (other == null ||
              other == focus ||
              other.context?.findAncestorWidgetOfExactType<EditableText>() ==
                  null) {
            focus.requestFocus();
          }
        });
      }
    }
  }

  bool get botChat => widget.chat.isBot || widget.peer?.isBot == true;
  bool get needsBotStart =>
      botChat &&
      rows.isEmpty &&
      error == null &&
      !s.option('botStarted-${widget.chat.id}', false);
  Future<void> startBot() async {
    if (sending || loading) return;
    setState(() => sending = true);
    try {
      await s.store.send(widget.chat.id, actor, '/start');
      await s.setOption('botStarted-${widget.chat.id}', true);
      if (mounted) await reload();
    } catch (e) {
      if (mounted) report(context, e);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> chooseSticker() async {
    final sticker = await showModalBottomSheet<PingrSticker>(
      context: context,
      showDragHandle: true,
      builder: (_) => const StickerPicker(),
    );
    if (sticker == null || !mounted || sending) return;
    setState(() => sending = true);
    try {
      await s.store.send(
        widget.chat.id,
        actor,
        sticker.message,
        reply: reply?.id,
      );
      if (mounted) {
        setState(() => reply = null);
        await reload();
      }
    } catch (e) {
      if (mounted) report(context, e);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> chooseEmoji() async {
    final emoji = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => const EmojiPicker(),
    );
    if (emoji == null || !mounted) return;
    final selection = input.selection;
    final start = selection.isValid ? selection.start : input.text.length;
    final end = selection.isValid ? selection.end : start;
    input.value = TextEditingValue(
      text: input.text.replaceRange(start, end, emoji),
      selection: TextSelection.collapsed(offset: start + emoji.length),
    );
    if (editing == null) s.edit(actor, widget.chat.id, input.text);
    focus.requestFocus();
  }

  Future<void> acceptFile(String path) async {
    if (sending ||
        recording ||
        editing != null ||
        ModalRoute.of(context)?.isCurrent == false)
      return;
    final file = File(path);
    if (!await file.exists())
      throw const FormatException('Перетащите файл, а не папку');
    if (await file.length() > 10 * 1024 * 1024)
      throw const FormatException('Вложение должно быть не больше 10 МБ');
    if (mounted) setState(() => attachment = path);
  }

  void cancelEdit() {
    setState(() {
      editing = null;
      input.text = beforeEdit;
    });
    s.edit(actor, widget.chat.id, input.text);
  }

  Future<void> toggleRecording({bool discard = false}) async {
    if (recordBusy || sending || editing != null) return;
    setState(() => recordBusy = true);
    try {
      if (recording) {
        recordTimer?.cancel();
        await amplitude?.cancel();
        final result = await recorder!.stop();
        if (!mounted) return;
        setState(() {
          recording = false;
          if (!discard && result != null) attachment = result;
          recordPaused = false;
          recordClock.stop();
        });
        await s.saveVoiceDraft(
          actor,
          widget.chat.id,
          discard ? '' : result ?? '',
          draftStore,
        );
        if (discard && result != null) {
          await File(result).delete();
          recordedPath = null;
        }
      } else {
        recorder ??= AudioRecorder();
        if (!await recorder!.hasPermission())
          throw const FormatException(
            'Разрешите доступ к микрофону в настройках системы',
          );
        final temp = Directory(p.join(s.store.root.path, 'voice-temp'));
        await temp.create(recursive: true);
        recordedPath = p.join(
          temp.path,
          'pingr-voice-${DateTime.now().microsecondsSinceEpoch}.wav',
        );
        await recorder!.start(
          const RecordConfig(
            encoder: AudioEncoder.wav,
            sampleRate: 16000,
            numChannels: 1,
            autoGain: true,
            echoCancel: true,
            noiseSuppress: true,
          ),
          path: recordedPath!,
        );
        recordClock.reset();
        recordClock.start();
        recordPaused = false;
        recordStarted = DateTime.now();
        recordSeconds = 0;
        recordBars.clear();
        if (!mounted) {
          await recorder!.cancel();
          return;
        }
        setState(() => recording = true);
        amplitude = recorder!
            .onAmplitudeChanged(const Duration(milliseconds: 120))
            .listen((a) {
              if (mounted && !recordPaused)
                setState(() {
                  recordBars.add(
                    math
                        .pow(10, a.current.clamp(-60, 0) / 35)
                        .toDouble()
                        .clamp(.04, 1),
                  );
                  if (recordBars.length > 48) recordBars.removeAt(0);
                });
            });
        recordTimer = Timer.periodic(const Duration(seconds: 1), (_) {
          if (!mounted) return;
          setState(() => recordSeconds = recordClock.elapsed.inSeconds);
          if (recordSeconds >= 300) unawaited(toggleRecording());
        });
      }
    } catch (e) {
      if (mounted) report(context, e);
    } finally {
      if (mounted) setState(() => recordBusy = false);
    }
  }

  Future<void> pauseRecording() async {
    if (recordBusy || !recording) return;
    setState(() => recordBusy = true);
    try {
      if (recordPaused) {
        await recorder!.resume();
        recordClock.start();
      } else {
        await recorder!.pause();
        recordClock.stop();
      }
      if (mounted) setState(() => recordPaused = !recordPaused);
    } catch (e) {
      if (mounted) report(context, e);
    } finally {
      if (mounted) setState(() => recordBusy = false);
    }
  }

  Future<void> removeAttachment() async {
    final file = attachment;
    setState(() => attachment = null);
    if (file != null && file == recordedPath) {
      await s.saveVoiceDraft(actor, widget.chat.id, '', draftStore);
      try {
        await File(file).delete();
      } on FileSystemException {}
      recordedPath = null;
    }
  }

  Future<void> callPeer() async {
    try {
      final service = servicesOf(s);
      if (service == null) throw const FormatException('Связь недоступна');
      await service.calls.start(widget.chat.id);
    } catch (e) {
      if (!mounted) return;
      final store = s.store;
      if (e is CloudFailure && e.code == 'PGRST202' && store is CloudStore) {
        await showCallServerSetup(context, store.config.url);
      } else {
        report(context, e);
      }
    }
  }

  void enterSelection([Message? message]) {
    focus.unfocus();
    setState(() {
      selecting = true;
      if (message != null) selection.add(message.id);
    });
  }

  void exitSelection() {
    setState(() {
      selecting = false;
      selection.clear();
    });
  }

  void toggleSelected(Message m) {
    setState(() {
      if (!selection.add(m.id)) selection.remove(m.id);
    });
  }

  Future<void> forwardSelected() async {
    if (batchBusy) return;
    final messages = rows
        .where((m) => selection.contains(m.id) && !m.deleted && !m.hidden)
        .toList()
        .reversed
        .toList();
    final chats = await s.store.chats(actor, '');
    if (!mounted) return;
    final target = await showModalBottomSheet<Chat>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const ListTile(title: Text('Переслать в диалог')),
            for (final c in chats)
              ListTile(
                leading: const Icon(CupertinoIcons.chat_bubble),
                title: NameWithBadge(name: c.title, badge: c.isSelf ? null : PublicProfileBadge(c.peerId)),
                onTap: () => Navigator.pop(ctx, c),
              ),
          ],
        ),
      ),
    );
    if (target == null || !mounted) return;
    setState(() => batchBusy = true);
    var sent = 0;
    try {
      for (final m in messages) {
        File? file;
        if (m.mediaPath != null) {
          final cached = await s.store.attachment(m.mediaPath!);
          final name = attachmentName(
            m.mediaPath!,
          ).replaceAll(RegExp(r'[<>:"/\\|?*]'), '_');
          final dir = await Directory(
            p.join(s.store.root.path, 'forward-temp'),
          ).create(recursive: true);
          file = await cached.copy(p.join(dir.path, name));
          await file.setLastModified(
            DateTime.fromMillisecondsSinceEpoch(m.timestamp),
          );
        }
        try {
          await s.store.send(
            target.id,
            actor,
            stickerFromText(m.text) != null ? m.text : '↪ Переслано\n${m.text}',
            source: file?.path,
          );
          sent++;
          if (mounted) setState(() => selection.remove(m.id));
        } finally {
          if (file != null)
            try {
              await file.delete();
            } on FileSystemException {}
        }
      }
      if (mounted) {
        exitSelection();
        report(context, 'Переслано: $sent');
      }
    } catch (e) {
      if (mounted) report(context, 'Переслано $sent из ${messages.length}. $e');
    } finally {
      if (mounted) setState(() => batchBusy = false);
    }
  }

  Future<void> deleteSelected() async {
    if (selection.isEmpty || batchBusy) return;
    final messages = rows.where((m) => selection.contains(m.id)).toList();
    final own = messages.every((m) => m.senderId == actor);
    final everyone = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Удалить ${messages.length} сообщений?'),
        content: const Text(
          'У всех можно удалить только собственные сообщения.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Отмена'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('У меня'),
          ),
          if (own)
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('У всех'),
            ),
        ],
      ),
    );
    if (everyone == null || !mounted) return;
    setState(() => batchBusy = true);
    try {
      for (final m in messages) {
        await s.store.deleteMessage(
          widget.chat.id,
          actor,
          m.id,
          everyone: everyone,
        );
        if (mounted) setState(() => selection.remove(m.id));
      }
      await reload();
      if (mounted && selection.isEmpty) exitSelection();
    } catch (e) {
      if (mounted) report(context, e);
    } finally {
      if (mounted) setState(() => batchBusy = false);
    }
  }

  Future<void> findDate() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(2020),
      lastDate: DateTime(now.year + 1),
    );
    if (day == null || !mounted) return;
    setState(() => loading = true);
    try {
      while (hasOlder &&
          rows.isNotEmpty &&
          DateTime.fromMillisecondsSinceEpoch(
            rows.last.timestamp,
          ).isAfter(day)) {
        final previous = rows.last.id;
        await older();
        if (rows.last.id == previous) break;
      }
      if (mounted) setState(() => dateFilter = day);
    } catch (e) {
      if (mounted) report(context, e);
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Future<void> scheduleMessage() async {
    if (sending || recording) return;
    if (s.store is! CloudStore) {
      report(
        context,
        const FormatException('Серверная отправка доступна в облачном профиле'),
      );
      return;
    }
    if (input.text.trim().isEmpty ||
        attachment != null ||
        editing != null ||
        reply != null) {
      report(
        context,
        const FormatException(
          'Для отложенной отправки введите текст без вложения и цитаты',
        ),
      );
      return;
    }
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(now.add(const Duration(minutes: 5))),
    );
    if (time == null || !mounted) return;
    final due = DateTime(day.year, day.month, day.day, time.hour, time.minute),
        text = input.text;
    if (due.isBefore(DateTime.now().add(const Duration(seconds: 5)))) {
      report(context, const FormatException('Выберите время в будущем'));
      return;
    }
    final signature = '${widget.chat.id}|$text|${due.millisecondsSinceEpoch}';
    if (scheduleSignature != signature) {
      scheduleSignature = signature;
      scheduleNonce = newNonce();
    }
    setState(() => sending = true);
    try {
      await (s.store as CloudStore).featureRpc('schedule', {
        'p_chat': widget.chat.id,
        'p_text': text,
        'p_due': due.millisecondsSinceEpoch,
        'p_nonce': scheduleNonce,
      });
      s.edit(actor, widget.chat.id, '');
      if (mounted) {
        input.clear();
        report(
          context,
          'Сообщение запланировано. Отправка сервером в течение минуты после выбранного времени.',
        );
      }
      scheduleSignature = null;
      scheduleNonce = null;
    } catch (e) {
      if (mounted) report(context, e);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> scheduledMessages() async {
    if (s.store is! CloudStore) return;
    try {
      final store = s.store as CloudStore;
      final values =
          (await store.featureRpc('scheduled', {'p_chat': widget.chat.id})
                  as List)
              .cast<Map>();
      if (!mounted) return;
      await showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(title: Text('Отложенные сообщения')),
              if (values.isEmpty)
                const ListTile(title: Text('Нет запланированных сообщений')),
              for (final m in values)
                ListTile(
                  title: Text(
                    m['text'] as String,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    DateTime.fromMillisecondsSinceEpoch(
                      m['due'] as int,
                    ).toString().substring(0, 16),
                  ),
                  trailing: IconButton(
                    tooltip: 'Отменить отправку',
                    icon: const Icon(CupertinoIcons.trash),
                    onPressed: () async {
                      try {
                        await store.featureRpc('cancel_scheduled', {
                          'p_id': m['id'],
                        });
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (e) {
                        if (ctx.mounted) report(ctx, e);
                      }
                    },
                  ),
                ),
            ],
          ),
        ),
      );
    } catch (e) {
      if (mounted) report(context, e);
    }
  }

  Future<void> moreActions() async {
    final value = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final v in [
              ('media', 'Вложения диалога', CupertinoIcons.photo_on_rectangle),
              ('pins', 'Закреплённые сообщения', CupertinoIcons.pin),
              ('date', 'Поиск по дате', CupertinoIcons.calendar),
              ('wallpaper', 'Фон этого чата', CupertinoIcons.photo),
              ('schedule', 'Отправить позже', CupertinoIcons.clock),
              ('scheduled', 'Отложенные сообщения', CupertinoIcons.time),
              (
                'select',
                'Выбрать сообщения',
                CupertinoIcons.check_mark_circled,
              ),
            ])
              ListTile(
                leading: Icon(v.$3),
                title: Text(v.$2),
                onTap: () => Navigator.pop(ctx, v.$1),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (value) {
      case 'media':
        await showMedia();
      case 'pins':
        await showPins();
      case 'date':
        await findDate();
      case 'wallpaper':
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ChatWallpaperScreen(chat: widget.chat.id),
          ),
        );
      case 'schedule':
        await scheduleMessage();
      case 'scheduled':
        await scheduledMessages();
      case 'select':
        enterSelection();
    }
  }

  Future<void> showMedia() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => MediaGallery(
          store: s.store,
          chat: widget.chat.id,
          actor: actor,
          openFile: viewFile,
        ),
      ),
    );
  }

  Future<void> showPins() async {
    try {
      final next = await s.store.pinnedMessages(widget.chat.id, actor);
      pinsAvailable = true;
      if (!mounted) return;
      setState(() => pins = next);
      await showModalBottomSheet(
        context: context,
        showDragHandle: true,
        builder: (ctx) => SafeArea(
          child: ListView(
            shrinkWrap: true,
            children: [
              const ListTile(title: Text('Закреплённые сообщения')),
              if (next.isEmpty)
                const ListTile(title: Text('Пока нет закреплённых сообщений')),
              for (final m in next)
                ListTile(
                  leading: const Icon(CupertinoIcons.pin),
                  title: EmojiText(
                    m.text.isEmpty ? 'Вложение' : stickerLabel(m.text),
                    size: 14,
                  ),
                  subtitle: Text(
                    MaterialLocalizations.of(ctx).formatShortDate(
                      DateTime.fromMillisecondsSinceEpoch(m.timestamp),
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    menu(m);
                  },
                ),
            ],
          ),
        ),
      );
    } catch (e) {
      if (mounted) report(context, e);
    }
  }

  Future<void> pick() async {
    try {
      final result = await FilePicker.platform.pickFiles();
      if (mounted && result != null)
        await acceptFile(result.files.single.path!);
    } catch (e) {
      if (mounted) report(context, e);
    }
  }

  /// Opens the poll composer and publishes the poll through [polls].
  Future<void> composePoll() async {
    final controller = polls;
    if (controller == null) return;
    final draft = await showDialog<_PollDraft>(
      context: context,
      builder: (_) => const _PollComposer(),
    );
    if (draft == null || !mounted) return;
    try {
      final created = await controller.create(
        chat: widget.chat.id,
        question: draft.question,
        options: draft.options,
        multiple: draft.multiple,
        anonymous: draft.anonymous,
      );
      if (created == null) {
        if (mounted) {
          report(context, const FormatException('Не удалось создать опрос'));
        }
        return;
      }
      await reload();
    } catch (e) {
      if (mounted) report(context, e);
    }
  }

  Future<void> viewFile(String relative) async {
    try {
      if (isPhoto(relative)) {
        final media = await s.store.mediaMessages(widget.chat.id, actor);
        final photos = media.where((m) => isPhoto(m.mediaPath)).toList();
        final index = photos.indexWhere((m) => m.mediaPath == relative);
        if (!mounted || index < 0) return;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) =>
                PhotoViewer(store: s.store, photos: photos, initial: index),
          ),
        );
        return;
      }
      final yes = s.appearance.confirmFiles
          ? await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Открыть вложение?'),
                content: Text(attachmentName(relative)),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx, false),
                    child: const Text('Отмена'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Открыть'),
                  ),
                ],
              ),
            )
          : true;
      if (yes != true) return;
      final file = await s.store.attachment(relative);
      if (!mounted) return;
      if (Platform.isWindows) {
        if (!await launchUrl(
          Uri.file(file.path, windows: true),
          mode: LaunchMode.externalApplication,
        )) {
          throw const FormatException('Не удалось открыть вложение');
        }
        return;
      }
      final result = await OpenFilex.open(file.path);
      if (result.type != ResultType.done) throw FormatException(result.message);
    } catch (e) {
      if (mounted) report(context, e);
    }
  }

  void quote(Message m) {
    if (sending || recording || recordBusy) return;
    if (editing != null) cancelEdit();
    setState(() => reply = m);
    focus.requestFocus();
  }

  Future<void> menu(Message m) async {
    if (sending || recording || recordBusy) return;
    final value = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Wrap(
              children: [
                for (final emoji in reactionEmojis)
                  IconButton(
                    tooltip: emoji,
                    onPressed: () => Navigator.pop(ctx, emoji),
                    icon: EmojiText(emoji, size: 25),
                  ),
              ],
            ),
            ListTile(
              leading: const Icon(CupertinoIcons.reply),
              title: const Text('Ответить'),
              onTap: () => Navigator.pop(ctx, 'reply'),
            ),
            ListTile(
              leading: const Icon(CupertinoIcons.check_mark_circled),
              title: const Text('Выбрать'),
              onTap: () => Navigator.pop(ctx, 'select'),
            ),
            ListTile(
              leading: const Icon(CupertinoIcons.arrowshape_turn_up_right),
              title: const Text('Переслать'),
              onTap: () => Navigator.pop(ctx, 'forward'),
            ),
            if (m.senderId == actor &&
                !isVoice(m.mediaPath) &&
                stickerFromText(m.text) == null)
              ListTile(
                leading: const Icon(CupertinoIcons.pencil),
                title: const Text('Редактировать'),
                onTap: () => Navigator.pop(ctx, 'edit'),
              ),
            ListTile(
              leading: const Icon(CupertinoIcons.pin),
              title: Text(m.pinned ? 'Открепить' : 'Закрепить'),
              onTap: () => Navigator.pop(ctx, 'pin'),
            ),
            ListTile(
              leading: const Icon(CupertinoIcons.trash),
              title: const Text('Удалить'),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
            if (m.text.isNotEmpty)
              ListTile(
                leading: const Icon(CupertinoIcons.doc_on_doc),
                title: const Text('Скопировать текст'),
                onTap: () => Navigator.pop(ctx, 'copy'),
              ),
          ],
        ),
      ),
    );
    if (value == null || !mounted) return;
    if (value == 'select') {
      enterSelection(m);
      return;
    }
    if (value == 'forward') {
      enterSelection(m);
      await forwardSelected();
      return;
    }
    if (value == 'edit') {
      if (editing == null) beforeEdit = input.text;
      setState(() {
        editing = m;
        reply = null;
        attachment = null;
        input.text = m.text;
      });
      input.selection = TextSelection.collapsed(offset: input.text.length);
      focus.requestFocus();
      return;
    }
    if (value == 'delete') {
      final everyone = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Удалить сообщение?'),
          content: const Text(
            'Удаление для себя скроет сообщение только в вашем аккаунте. Удалить у всех можно свои сообщения.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Отмена'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('У меня'),
            ),
            if (m.senderId == actor)
              FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('У всех'),
              ),
          ],
        ),
      );
      if (everyone == null || !mounted) return;
      try {
        await s.store.deleteMessage(
          widget.chat.id,
          actor,
          m.id,
          everyone: everyone,
        );
        await reload();
      } catch (e) {
        if (mounted) report(context, e);
      }
      return;
    }
    if (value == 'pin') {
      try {
        await s.store.pinMessage(widget.chat.id, actor, m.id, !m.pinned);
        pinsAvailable = true;
        await reload();
      } catch (e) {
        if (mounted) report(context, e);
      }
      return;
    }
    if (value == 'reply') {
      quote(m);
      return;
    }
    if (value == 'copy') {
      await Clipboard.setData(ClipboardData(text: m.text));
      return;
    }
    try {
      await s.store.react(widget.chat.id, actor, m.id, value);
      await reload();
    } catch (e) {
      if (mounted) report(context, e);
    }
  }

  Widget bubble(Message m, {bool tail = true}) {
    final a = s.appearance,
        scheme = Theme.of(context).colorScheme,
        mine = m.senderId == actor;
    final fg = messageForeground(scheme, a, mine);
    final time = DateTime.fromMillisecondsSinceEpoch(m.timestamp);
    final content = Dismissible(
      key: ValueKey(m.id),
      direction: selecting
          ? DismissDirection.none
          : DismissDirection.endToStart,
      background: const Align(
        alignment: Alignment.centerRight,
        child: Icon(CupertinoIcons.reply),
      ),
      confirmDismiss: (_) async {
        quote(m);
        return false;
      },
      child: Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: GestureDetector(
          onLongPress: () => menu(m),
          onSecondaryTap: () => menu(m),
          child: Container(
            key: ValueKey('bubble-${m.id}'),
            margin: EdgeInsets.symmetric(vertical: a.messageGap / 2),
            constraints: BoxConstraints(
              maxWidth: ((paneWidth - 20) * a.bubbleWidth).clamp(0, 640),
            ),
            padding: EdgeInsets.fromLTRB(
              a.messagePadding + (mine ? 3 : 10),
              a.messagePadding - 2,
              a.messagePadding + (mine ? 10 : 3),
              a.messagePadding - 3,
            ),
            decoration: stickerFromText(m.text) != null
                ? null
                : messageDecoration(scheme, a, mine, tail: tail),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (m.quote != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 5),
                    padding: const EdgeInsets.only(left: 8),
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(
                          width: 2,
                          color: fg.withValues(alpha: .5),
                        ),
                      ),
                    ),
                    child: Text(
                      stickerLabel(m.quote!),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: fg, fontStyle: FontStyle.italic),
                    ),
                  ),
                if (stickerFromText(m.text) != null)
                  StickerImage(
                    stickerFromText(m.text)!,
                    size: math.min(176.0, math.max(80.0, paneWidth * .4)),
                  ),
                if (m.text.isNotEmpty && stickerFromText(m.text) == null)
                  EmojiText(
                    visibleMessageText(m.text),
                    size: a.font,
                    color: fg,
                    weight: a.boldMessages ? FontWeight.w600 : null,
                  ),
                if (polls != null && polls!.pollForMessage(m.id) != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: AnimatedBuilder(
                      animation: polls!,
                      builder: (context, _) {
                        final p = polls!.pollForMessage(m.id);
                        if (p == null) return const SizedBox.shrink();
                        return PollCard(
                          key: ValueKey('poll-${p.id}'),
                          poll: p,
                          controller: polls!,
                          mine: mine,
                          foreground: fg,
                        );
                      },
                    ),
                  ),
                if (isVoice(m.mediaPath))
                  VoicePlayer(
                    key: ValueKey('voice-${m.id}'),
                    store: s.store,
                    path: m.mediaPath!,
                    autoLoad: servicesOf(s)?.autoMedia ?? false,
                    color: fg,
                  ),
                if (isPhoto(m.mediaPath))
                  PhotoAttachment(
                    key: ValueKey('photo-${m.id}'),
                    store: s.store,
                    path: m.mediaPath!,
                    autoLoad: servicesOf(s)?.autoMedia ?? false,
                    open: () => viewFile(m.mediaPath!),
                  ),
                if (m.mediaPath != null && !isVoice(m.mediaPath))
                  TextButton.icon(
                    onPressed: () => viewFile(m.mediaPath!),
                    icon: Icon(
                      isPhoto(m.mediaPath)
                          ? CupertinoIcons.photo
                          : CupertinoIcons.doc,
                      color: fg,
                      size: 19,
                    ),
                    label: Text(
                      attachmentName(m.mediaPath!),
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: fg),
                    ),
                  ),
                if (m.reactions.isNotEmpty)
                  Wrap(
                    children: [
                      for (final e in m.reactions.toSet())
                        Padding(
                          padding: const EdgeInsets.only(right: 4),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () async {
                              try {
                                await s.store.react(
                                  widget.chat.id,
                                  actor,
                                  m.id,
                                  e,
                                );
                                await reload();
                              } catch (error) {
                                if (mounted) report(context, error);
                              }
                            },
                            child: EmojiText(
                              '$e ${m.reactions.where((x) => x == e).length}',
                              size: 13,
                              color: fg,
                            ),
                          ),
                        ),
                    ],
                  ),
                if (m.editedAt != null)
                  Text(
                    'изменено',
                    style: TextStyle(
                      fontSize: 9,
                      color: fg.withValues(alpha: .65),
                    ),
                  ),
                if (m.pinned)
                  Icon(CupertinoIcons.pin_fill, size: 11, color: fg),
                if (a.showTime || (a.showRead && mine && !widget.chat.isSelf))
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (a.showTime)
                          Text(
                            messageTime(time, a.clock24),
                            style: TextStyle(
                              fontSize: 10,
                              color: fg.withValues(alpha: .65),
                            ),
                          ),
                        if (a.showRead && mine && !widget.chat.isSelf) ...[
                          const SizedBox(width: 4),
                          Icon(
                            m.isRead
                                ? CupertinoIcons.check_mark_circled
                                : CupertinoIcons.checkmark,
                            size: 12,
                            color: fg,
                            semanticLabel: m.isRead
                                ? 'Прочитано'
                                : 'Отправлено',
                          ),
                        ],
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    final keyboard = m.keyboard;
    final bubbleBody = keyboard == null || keyboard.isEmpty
        ? content
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              content,
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
                child: BotInlineKeyboard(
                  key: ValueKey('inline-${m.id}'),
                  keyboard: keyboard,
                  foreground: fg,
                  onCallback: (button) => pressCallback(m, button),
                ),
              ),
            ],
          );
    return selecting
        ? MessageSelectionRow(
            key: ValueKey('selection-${m.id}'),
            selected: selection.contains(m.id),
            onToggle: () => toggleSelected(m),
            child: bubbleBody,
          )
        : bubbleBody;
  }

  /// Callback press: no caption is echoed into the chat, only callback_data is
  /// posted to the backend. The pressed bubble keeps a spinner until the reply
  /// arrives, then the history reloads to pick up the bot answer.
  Future<void> pressCallback(Message m, InlineButton button) async {
    final data = button.callback;
    if (data == null || callbackBusy.contains('${m.id}:$data')) return;
    setState(() => callbackBusy.add('${m.id}:$data'));
    try {
      await s.store.callback(widget.chat.id, actor, m.id, data);
      await reload();
    } catch (error) {
      if (mounted) report(context, error);
    } finally {
      if (mounted) setState(() => callbackBusy.remove('${m.id}:$data'));
    }
  }

  Widget contextStrip(
    IconData icon,
    String text,
    String tooltip,
    VoidCallback? close,
  ) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 10, 0),
      child: Row(
        children: [
          Icon(icon, size: 18, color: scheme.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
            ),
          ),
          action(tooltip, CupertinoIcons.xmark, close),
        ],
      ),
    );
  }

  Widget messageAt(int i, List<Message> history) {
    final m = history[i];
    final date = DateTime.fromMillisecondsSinceEpoch(m.timestamp);
    final firstOfDay =
        i == history.length - 1 ||
        !DateUtils.isSameDay(
          date,
          DateTime.fromMillisecondsSinceEpoch(history[i + 1].timestamp),
        );
    return MotionEntry(
      key: ValueKey('entry-${m.id}'),
      child: Column(
        children: [
          if (firstOfDay && s.appearance.showDates)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Text(
                MaterialLocalizations.of(context).formatShortDate(date),
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.w500,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          bubble(
            m,
            tail:
                i == 0 ||
                history[i - 1].senderId != m.senderId ||
                history[i - 1].timestamp - m.timestamp > 120000 ||
                !DateUtils.isSameDay(
                  date,
                  DateTime.fromMillisecondsSinceEpoch(history[i - 1].timestamp),
                ),
          ),
        ],
      ),
    );
  }

  Widget historyPane() => ChatBackdrop(
    appearance: s.appearance,
    imagePath: s.option('wallpaper-${widget.chat.id}', ''),
    dim: s.option<num>('dim-${widget.chat.id}', .25).toDouble(),
    child: LayoutBuilder(
      builder: (context, box) {
        paneWidth = box.maxWidth;
        final needle = messageQuery.trim().toLowerCase();
        final live = rows
            .where(
              (m) =>
                  !m.deleted &&
                  !m.hidden &&
                  (dateFilter == null ||
                      DateUtils.isSameDay(
                        dateFilter,
                        DateTime.fromMillisecondsSinceEpoch(m.timestamp),
                      )),
            )
            .toList();
        final visible = needle.isEmpty
            ? live
            : live
                  .where(
                    (m) =>
                        m.text.toLowerCase().contains(needle) ||
                        (m.mediaPath ?? '').toLowerCase().contains(needle),
                  )
                  .toList();
        if (loading) return const Center(child: CircularProgressIndicator());
        if (error != null && rows.isEmpty)
          return Center(
            child: TextButton(
              onPressed: reload,
              child: const Text('Нет соединения. Повторить загрузку'),
            ),
          );
        if (live.isEmpty && !hasOlder)
          return EmptyState(
            icon: widget.chat.isSelf
                ? CupertinoIcons.bookmark
                : CupertinoIcons.chat_bubble,
            title: widget.chat.isSelf ? 'Ваше избранное' : 'Начните разговор',
            detail: widget.chat.isSelf
                ? 'Заметки, фрагменты кода и важные файлы всегда под рукой.'
                : 'Напишите первое сообщение в этом диалоге.',
          );
        return Stack(
          children: [
            Column(
              children: [
                if (error != null)
                  Material(
                    color: Theme.of(context).colorScheme.errorContainer,
                    child: ListTile(
                      dense: true,
                      title: const Text('Не удалось обновить сообщения'),
                      trailing: TextButton(
                        onPressed: reload,
                        child: const Text('Повторить'),
                      ),
                    ),
                  ),
                if (needle.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      '${visible.length} совпадений в ${rows.length} загруженных сообщениях',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                Expanded(
                  child: visible.isEmpty && (!hasOlder || needle.isNotEmpty)
                      ? const EmptyState(
                          icon: CupertinoIcons.search,
                          title: 'Нет совпадений',
                          detail: 'Попробуйте другое слово.',
                        )
                      : Scrollbar(
                          controller: scroll,
                          child: ListView.builder(
                            keyboardDismissBehavior:
                                ScrollViewKeyboardDismissBehavior.onDrag,
                            reverse: true,
                            controller: scroll,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 14,
                            ),
                            itemCount:
                                visible.length +
                                (hasOlder && needle.isEmpty ? 1 : 0),
                            itemBuilder: (_, i) => i < visible.length
                                ? needle.isEmpty
                                      ? messageAt(i, visible)
                                      : bubble(visible[i])
                                : TextButton(
                                    onPressed: olderBusy ? null : older,
                                    child: Text(
                                      olderBusy
                                          ? 'Загрузка…'
                                          : 'Загрузить предыдущие сообщения',
                                    ),
                                  ),
                          ),
                        ),
                ),
              ],
            ),
            if (showJump)
              Positioned(
                right: 20,
                bottom: 18,
                child: FloatingActionButton.small(
                  tooltip: 'К последним сообщениям',
                  heroTag: null,
                  onPressed: () => scroll.animateTo(
                    0,
                    duration: s.appearance.animations
                        ? const Duration(milliseconds: 220)
                        : Duration.zero,
                    curve: Curves.easeOut,
                  ),
                  child: const Icon(CupertinoIcons.chevron_down, size: 20),
                ),
              ),
          ],
        );
      },
    ),
  );

  @override
  Widget build(BuildContext context) {
    final c = widget.chat, scheme = Theme.of(context).colorScheme;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true): send,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            setState(() => searching = true),
      },
      child: Scaffold(
        appBar: pingrBar(
          context,
          title: Row(
            children: [
              Avatar(
                saved: c.isSelf,
                user: widget.peer,
                label: c.title,
                size: 38,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            c.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        if (!c.isSelf) PublicProfileBadge(c.peerId),
                        if (botChat) const BotBadge(),
                      ],
                    ),
                    const SizedBox(height: 3),
                    ValueListenableBuilder<int>(
                      valueListenable: s.presence,
                      builder: (_, __, ___) => Text(
                        botChat
                            ? 'Автоматический аккаунт'
                            : c.isSelf
                            ? 'Личные заметки'
                            : s.appearance.showUsername && widget.peer != null
                            ? '@${widget.peer!.username}'
                            : s.appearance.showTyping &&
                                  s.typing(c.peerId, c.id)
                            ? 'Печатает…'
                            : s.appearance.showPresence
                            ? s.online(c.peerId)
                                  ? 'В сети'
                                  : 'Не в сети'
                            : 'Личный диалог',
                        style: TextStyle(
                          fontSize: 10,
                          fontWeight: FontWeight.w400,
                          color:
                              (s.appearance.showTyping &&
                                      s.typing(c.peerId, c.id)) ||
                                  (s.appearance.showPresence &&
                                      s.online(c.peerId))
                              ? scheme.primary
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actions: [
            if (!c.isSelf && !botChat)
              action(
                'Позвонить',
                CupertinoIcons.phone,
                recording || recordBusy ? null : callPeer,
              ),
            action('Ещё', CupertinoIcons.ellipsis_vertical, moreActions),
            action(
              'Поиск в диалоге',
              CupertinoIcons.search,
              () => setState(() {
                searching = !searching;
                messageQuery = '';
              }),
            ),

            const SizedBox(width: 12),
          ],
        ),
        body: DropTarget(
          enable:
              Platform.isWindows && !sending && !recording && editing == null,
          onDragEntered: (_) => setState(() => dropping = true),
          onDragExited: (_) => setState(() => dropping = false),
          onDragDone: (details) async {
            setState(() => dropping = false);
            try {
              if (details.files.length != 1)
                throw const FormatException('Добавляйте по одному файлу');
              await acceptFile(details.files.single.path);
            } catch (e) {
              if (mounted) report(context, e);
            }
          },
          child: SafeArea(
            child: Column(
              children: [
                if (botChat)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 6,
                    ),
                    child: Text(
                      'БОТ · На сообщения отвечает программа владельца бота.',
                      style: TextStyle(
                        fontSize: 11,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                if (searching)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 8),
                    child: TextField(
                      autofocus: true,
                      onChanged: (v) => setState(() => messageQuery = v),
                      decoration: InputDecoration(
                        hintText: 'Поиск в загруженных сообщениях',
                        prefixIcon: const Icon(CupertinoIcons.search, size: 17),
                        suffixIcon: action(
                          'Закрыть поиск',
                          CupertinoIcons.xmark,
                          () => setState(() {
                            searching = false;
                            messageQuery = '';
                          }),
                        ),
                      ),
                    ),
                  ),
                if (selecting)
                  Material(
                    color: scheme.primaryContainer,
                    child: Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        action(
                          'Снять выделение',
                          CupertinoIcons.xmark,
                          batchBusy ? null : exitSelection,
                        ),
                        Text('Выбрано: ${selection.length}'),
                        action(
                          'Переслать выбранные',
                          CupertinoIcons.arrowshape_turn_up_right,
                          batchBusy || selection.isEmpty
                              ? null
                              : forwardSelected,
                        ),
                        action(
                          'Удалить выбранные',
                          CupertinoIcons.trash,
                          batchBusy || selection.isEmpty
                              ? null
                              : deleteSelected,
                        ),
                        TextButton(
                          onPressed: batchBusy
                              ? null
                              : () => setState(
                                  () => selection.addAll(
                                    rows
                                        .where((m) => !m.deleted && !m.hidden)
                                        .map((m) => m.id),
                                  ),
                                ),
                          child: const Text('Выбрать загруженные'),
                        ),
                      ],
                    ),
                  ),
                if (dateFilter != null)
                  ListTile(
                    dense: true,
                    title: Text(
                      'Переписка за ${MaterialLocalizations.of(context).formatShortDate(dateFilter!)}',
                    ),
                    trailing: action(
                      'Сбросить дату',
                      CupertinoIcons.xmark,
                      () => setState(() => dateFilter = null),
                    ),
                  ),
                if (dropping)
                  const ListTile(
                    leading: Icon(CupertinoIcons.arrow_down_doc),
                    title: Text('Отпустите файл, чтобы прикрепить · до 10 МБ'),
                  ),
                if (pins.isNotEmpty)
                  ListTile(
                    dense: true,
                    leading: const Icon(CupertinoIcons.pin, size: 18),
                    title: Text(
                      pins.first.text.isEmpty
                          ? 'Закреплённое вложение'
                          : pins.first.text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    subtitle: Text('Закреплено: ${pins.length}'),
                    onTap: showPins,
                  ),
                Expanded(child: historyPane()),
                if (!selecting && needsBotStart)
                  BotStartBar(
                    key: const ValueKey('bot-start'),
                    onStart: loading || sending ? null : startBot,
                  ),
                if (!selecting && !needsBotStart)
                  AnimatedSize(
                    duration: motionDuration(context),
                    alignment: Alignment.bottomCenter,
                    child: Container(
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainer,
                        border: Border(
                          top: BorderSide(
                            color: scheme.outlineVariant,
                            width: .5,
                          ),
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (editing != null)
                            contextStrip(
                              CupertinoIcons.pencil,
                              'Редактирование сообщения',
                              'Отменить редактирование',
                              sending ? null : cancelEdit,
                            ),
                          if (recording)
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              child: Row(
                                children: [
                                  action(
                                    'Отменить запись',
                                    CupertinoIcons.trash,
                                    recordBusy
                                        ? null
                                        : () => toggleRecording(discard: true),
                                  ),
                                  Expanded(
                                    child: SizedBox(
                                      height: 32,
                                      child: CustomPaint(
                                        painter: WavePainter(
                                          recordBars,
                                          1,
                                          scheme.primary,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Text(
                                    '${audioTime(Duration(seconds: recordSeconds))} / 5:00',
                                  ),
                                  action(
                                    recordPaused
                                        ? 'Продолжить запись'
                                        : 'Пауза записи',
                                    recordPaused
                                        ? CupertinoIcons.play_fill
                                        : CupertinoIcons.pause_fill,
                                    recordBusy ? null : pauseRecording,
                                  ),
                                  action(
                                    'Завершить запись',
                                    CupertinoIcons.stop_circle,
                                    recordBusy ? null : toggleRecording,
                                  ),
                                ],
                              ),
                            ),
                          if (reply != null)
                            contextStrip(
                              CupertinoIcons.reply,
                              reply!.text.isEmpty
                                  ? 'Вложение'
                                  : stickerLabel(reply!.text),
                              'Убрать цитату',
                              sending
                                  ? null
                                  : () => setState(() => reply = null),
                            ),
                          if (attachment != null)
                            contextStrip(
                              CupertinoIcons.doc,
                              p.basename(attachment!),
                              'Убрать файл',
                              sending ? null : removeAttachment,
                            ),
                          if (attachment != null && isVoice(attachment))
                            Padding(
                              padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                              child: VoicePlayer(
                                key: ValueKey('preview-$attachment'),
                                store: s.store,
                                path: attachment!,
                                localPath: attachment!,
                                color: scheme.onSurface,
                                autoLoad: true,
                              ),
                            ),
                          if (needsBotStart)
                            BotStartBar(onStart: sending ? null : startBot),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(6, 10, 10, 10),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: action(
                                    context.s.t('poll_create'),
                                    CupertinoIcons.chart_bar_alt_fill,
                                    sending || recording || editing != null
                                        ? null
                                        : composePoll,
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 4),
                                  child: action(
                                    'Прикрепить файл',
                                    CupertinoIcons.paperclip,
                                    sending || recording || editing != null
                                        ? null
                                        : pick,
                                  ),
                                ),
                                const SizedBox(width: 3),
                                Expanded(
                                  child: EmojiInput(
                                    controller: input,
                                    builder: (fieldKey) => TextField(
                                      key: fieldKey,
                                      controller: input,
                                      focusNode: focus,
                                      enabled: !sending && !recording,
                                      autocorrect: s.appearance.spellCheck,
                                      enableSuggestions:
                                          s.appearance.spellCheck,
                                      keyboardType: TextInputType.multiline,
                                      textInputAction: s.appearance.sendOnEnter
                                          ? TextInputAction.send
                                          : TextInputAction.newline,
                                      onSubmitted: s.appearance.sendOnEnter
                                          ? (_) => send()
                                          : null,
                                      minLines: 1,
                                      maxLines: 5,
                                      onChanged: (value) => editing == null
                                          ? s.edit(actor, c.id, value)
                                          : null,
                                      decoration: InputDecoration(
                                        hintText: 'Сообщение',
                                        isDense: true,
                                        contentPadding:
                                            const EdgeInsets.symmetric(
                                              horizontal: 16,
                                              vertical: 12,
                                            ),
                                        suffixIcon: !s.appearance.emojiButton
                                            ? null
                                            : action(
                                                'Эмодзи',
                                                CupertinoIcons.smiley,
                                                sending ? null : chooseEmoji,
                                              ),
                                      ),
                                    ),
                                  ),
                                ),
                                if (!recording && editing == null)
                                  action(
                                    'Стикеры',
                                    CupertinoIcons.square_favorites,
                                    sending ? null : chooseSticker,
                                  ),
                                if (!recording && editing == null)
                                  action(
                                    'Записать голосовое',
                                    CupertinoIcons.mic,
                                    recordBusy || sending || attachment != null
                                        ? null
                                        : toggleRecording,
                                  ),
                                const SizedBox(width: 6),
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 3),
                                  child: ValueListenableBuilder<TextEditingValue>(
                                    valueListenable: input,
                                    builder: (_, value, __) =>
                                        IconButton.filled(
                                          tooltip: editing != null
                                              ? 'Сохранить изменения'
                                              : 'Отправить',
                                          onPressed:
                                              sending ||
                                                  recording ||
                                                  recordBusy ||
                                                  (value.text.trim().isEmpty &&
                                                      attachment == null &&
                                                      editing == null)
                                              ? null
                                              : send,
                                          style: IconButton.styleFrom(
                                            minimumSize: const Size(44, 44),
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(14),
                                            ),
                                          ),
                                          icon: sending
                                              ? const SizedBox(
                                                  width: 18,
                                                  height: 18,
                                                  child:
                                                      CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                      ),
                                                )
                                              : const Icon(
                                                  CupertinoIcons.paperplane,
                                                  size: 20,
                                                ),
                                        ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Result of the poll composer dialog.
class _PollDraft {
  final String question;
  final List<String> options;
  final bool multiple;
  final bool anonymous;

  const _PollDraft({
    required this.question,
    required this.options,
    required this.multiple,
    required this.anonymous,
  });
}

/// Collects the question, answer options and flags for a new poll.
class _PollComposer extends StatefulWidget {
  const _PollComposer();

  @override
  State<_PollComposer> createState() => _PollComposerState();
}

class _PollComposerState extends State<_PollComposer> {
  final question = TextEditingController();
  final options = <TextEditingController>[
    TextEditingController(),
    TextEditingController(),
  ];
  bool multiple = false, anonymous = false;

  @override
  void dispose() {
    question.dispose();
    for (final c in options) {
      c.dispose();
    }
    super.dispose();
  }

  void _addOption() {
    if (options.length >= 10) return;
    setState(() => options.add(TextEditingController()));
  }

  void _removeOption(int index) {
    if (options.length <= 2) return;
    setState(() {
      options.removeAt(index).dispose();
    });
  }

  bool get _valid =>
      question.text.trim().isNotEmpty &&
      options.where((c) => c.text.trim().isNotEmpty).length >= 2;

  void _submit() {
    if (!_valid) return;
    final texts = options
        .map((c) => c.text.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    Navigator.pop(
      context,
      _PollDraft(
        question: question.text.trim(),
        options: texts,
        multiple: multiple,
        anonymous: anonymous,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    return AlertDialog(
      title: Text(s.t('poll_create')),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: question,
              autofocus: true,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (_) => setState(() {}),
              decoration: InputDecoration(
                labelText: s.t('poll_question'),
                hintText: s.t('poll_question_hint'),
              ),
            ),
            const SizedBox(height: 16),
            Text(s.t('poll_options'), style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: 8),
            for (var i = 0; i < options.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: options[i],
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          isDense: true,
                          hintText: s.t1('poll_option_hint', {'n': i + 1}),
                        ),
                      ),
                    ),
                    if (options.length > 2)
                      IconButton(
                        tooltip: s.t('cancel'),
                        icon: const Icon(CupertinoIcons.minus_circle, size: 20),
                        onPressed: () => _removeOption(i),
                      ),
                  ],
                ),
              ),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: options.length >= 10 ? null : _addOption,
                icon: const Icon(CupertinoIcons.plus_circle, size: 18),
                label: Text(s.t('poll_add_option')),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: multiple,
              onChanged: (v) => setState(() => multiple = v),
              title: Text(s.t('poll_multiple')),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: anonymous,
              onChanged: (v) => setState(() => anonymous = v),
              title: Text(s.t('poll_anonymous')),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(s.cancel),
        ),
        FilledButton(
          onPressed: _valid ? _submit : null,
          child: Text(s.t('poll_publish')),
        ),
      ],
    );
  }
}

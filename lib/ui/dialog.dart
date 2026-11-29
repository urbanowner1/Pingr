import 'dart:io';
import 'dart:async';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:open_filex/open_filex.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import '../data/models.dart';
import '../data/session.dart';
import 'home.dart' show accounts;
import 'shared.dart';
import 'chat_surface.dart';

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

class _DialogState extends State<DialogScreen> {
  Timer? polling;
  double paneWidth = 600;
  bool searching = false, showJump = false;
  String messageQuery = '';
  @override
  void initState() {
    super.initState();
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
    }
  }

  @override
  void dispose() {
    polling?.cancel();
    input.dispose();
    focus.dispose();
    scroll.dispose();
    super.dispose();
  }

  Future<void> reload() async {
    try {
      final next = await s.store.messages(widget.chat.id, actor);
      if (mounted)
        setState(() {
          if (s.store.pagedHistory &&
              rows.isNotEmpty &&
              next.isNotEmpty &&
              next.any((m) => rows.any((old) => old.id == m.id))) {
            final merged = {
              for (final m in rows) m.id: m,
              for (final m in next) m.id: m,
            };
            rows = merged.values.toList()..sort((a, b) => b.id.compareTo(a.id));
          } else {
            rows = next;
            hasOlder = s.store.pagedHistory && next.length == 200;
          }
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
    if (sending || (input.text.trim().isEmpty && attachment == null)) return;
    setState(() => sending = true);
    try {
      await s.store.send(
        widget.chat.id,
        actor,
        input.text,
        source: attachment,
        reply: reply?.id,
      );
      s.edit(actor, widget.chat.id, '');
      if (Platform.isAndroid && s.appearance.haptics)
        await HapticFeedback.lightImpact();
      if (!mounted) return;
      input.clear();
      setState(() {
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
    s.edit(actor, widget.chat.id, input.text);
    focus.requestFocus();
  }

  Future<void> pick() async {
    try {
      final result = await FilePicker.platform.pickFiles();
      if (mounted && result != null)
        setState(() => attachment = result.files.single.path);
    } catch (e) {
      if (mounted) report(context, e);
    }
  }

  Future<void> viewFile(String relative) async {
    try {
      final yes = s.appearance.confirmFiles
          ? await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: const Text('Открыть вложение?'),
                content: Text(p.basename(relative)),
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
    setState(() => reply = m);
    focus.requestFocus();
  }

  Future<void> menu(Message m) async {
    final value = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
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
    return Dismissible(
      key: ValueKey(m.id),
      direction: DismissDirection.endToStart,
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
            decoration: messageDecoration(scheme, a, mine, tail: tail),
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
                      m.quote!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: fg, fontStyle: FontStyle.italic),
                    ),
                  ),
                if (m.text.isNotEmpty)
                  EmojiText(
                    visibleMessageText(m.text),
                    size: emojiOnly(visibleMessageText(m.text))
                        ? a.font * 2
                        : a.font,
                    color: fg,
                    weight: a.boldMessages ? FontWeight.w600 : null,
                  ),
                if (m.mediaPath != null)
                  TextButton.icon(
                    onPressed: () => viewFile(m.mediaPath!),
                    icon: Icon(CupertinoIcons.doc, color: fg, size: 19),
                    label: Text(
                      p.basename(m.mediaPath!),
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
                          child: EmojiText(
                            '$e ${m.reactions.where((x) => x == e).length}',
                            size: 13,
                            color: fg,
                          ),
                        ),
                    ],
                  ),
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

  Widget messageAt(int i) {
    final m = rows[i];
    final date = DateTime.fromMillisecondsSinceEpoch(m.timestamp);
    final firstOfDay =
        i == rows.length - 1 ||
        !DateUtils.isSameDay(
          date,
          DateTime.fromMillisecondsSinceEpoch(rows[i + 1].timestamp),
        );
    return Column(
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
              rows[i - 1].senderId != m.senderId ||
              rows[i - 1].timestamp - m.timestamp > 120000 ||
              !DateUtils.isSameDay(
                date,
                DateTime.fromMillisecondsSinceEpoch(rows[i - 1].timestamp),
              ),
        ),
      ],
    );
  }

  Widget historyPane() => ChatBackdrop(
    appearance: s.appearance,
    child: LayoutBuilder(
      builder: (context, box) {
        paneWidth = box.maxWidth;
        final needle = messageQuery.trim().toLowerCase();
        final visible = needle.isEmpty
            ? rows
            : rows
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
        if (rows.isEmpty)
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
                  child: visible.isEmpty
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
                                      ? messageAt(i)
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
                    Text(
                      c.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    ValueListenableBuilder<int>(
                      valueListenable: s.presence,
                      builder: (_, __, ___) => Text(
                        c.isSelf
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
            action(
              'Поиск в диалоге',
              CupertinoIcons.search,
              () => setState(() {
                searching = !searching;
                messageQuery = '';
              }),
            ),
            action(
              'Сменить профиль',
              CupertinoIcons.person_2,
              () => accounts(context),
            ),
            const SizedBox(width: 12),
          ],
        ),
        body: SafeArea(
          child: Column(
            children: [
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
              Expanded(child: historyPane()),
              Container(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainer,
                  border: Border(
                    top: BorderSide(color: scheme.outlineVariant, width: .5),
                  ),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (reply != null)
                      contextStrip(
                        CupertinoIcons.reply,
                        reply!.text.isEmpty ? 'Вложение' : reply!.text,
                        'Убрать цитату',
                        sending ? null : () => setState(() => reply = null),
                      ),
                    if (attachment != null)
                      contextStrip(
                        CupertinoIcons.doc,
                        p.basename(attachment!),
                        'Убрать файл',
                        sending
                            ? null
                            : () => setState(() => attachment = null),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 10, 10, 10),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: action(
                              'Прикрепить файл',
                              CupertinoIcons.paperclip,
                              sending ? null : pick,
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
                                enabled: !sending,
                                autocorrect: s.appearance.spellCheck,
                                enableSuggestions: s.appearance.spellCheck,
                                keyboardType: TextInputType.multiline,
                                textInputAction: s.appearance.sendOnEnter
                                    ? TextInputAction.send
                                    : TextInputAction.newline,
                                onSubmitted: s.appearance.sendOnEnter
                                    ? (_) => send()
                                    : null,
                                minLines: 1,
                                maxLines: 5,
                                onChanged: (value) =>
                                    s.edit(actor, c.id, value),
                                decoration: InputDecoration(
                                  hintText: 'Сообщение',
                                  isDense: true,
                                  contentPadding: const EdgeInsets.symmetric(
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
                          const SizedBox(width: 10),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 3),
                            child: ValueListenableBuilder<TextEditingValue>(
                              valueListenable: input,
                              builder: (_, value, __) => IconButton.filled(
                                tooltip: 'Отправить',
                                onPressed:
                                    sending ||
                                        (value.text.trim().isEmpty &&
                                            attachment == null)
                                    ? null
                                    : send,
                                style: IconButton.styleFrom(
                                  minimumSize: const Size(44, 44),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                                icon: sending
                                    ? const SizedBox(
                                        width: 18,
                                        height: 18,
                                        child: CircularProgressIndicator(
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
            ],
          ),
        ),
      ),
    );
  }
}

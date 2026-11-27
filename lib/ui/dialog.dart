import 'dart:io';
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

class DialogScreen extends StatefulWidget {
  final Chat chat;
  const DialogScreen({super.key, required this.chat});
  @override
  State<DialogScreen> createState() => _DialogState();
}

class _DialogState extends State<DialogScreen> {
  final input = TextEditingController(),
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
    }
  }

  @override
  void dispose() {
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
          rows = next;
          loading = false;
          error = null;
        });
    } catch (e) {
      if (mounted)
        setState(() {
          error = e;
          loading = false;
        });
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
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> chooseEmoji() async {
    final emoji = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Wrap(
            children: [
              for (final value in emojiAssets.keys)
                IconButton(
                  tooltip: value,
                  onPressed: () => Navigator.pop(ctx, value),
                  icon: EmojiText(value, size: 28),
                ),
            ],
          ),
        ),
      ),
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
      final file = File(p.join(s.store.root.path, relative));
      if (!await file.exists()) throw const FormatException('Файл отсутствует');
      if (!mounted) return;
      final yes = await showDialog<bool>(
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
      );
      if (yes != true) return;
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
                for (final emoji in emojiAssets.keys)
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

  Widget bubble(Message m) {
    final a = s.appearance,
        scheme = Theme.of(context).colorScheme,
        mine = m.senderId == actor;
    final fg = mine ? scheme.onPrimaryContainer : scheme.onSurface;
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
            margin: const EdgeInsets.symmetric(vertical: 3),
            constraints: BoxConstraints(
              maxWidth: MediaQuery.sizeOf(context).width.clamp(0, 760) * .79,
            ),
            padding: const EdgeInsets.fromLTRB(13, 9, 13, 6),
            decoration: BoxDecoration(
              color: mine
                  ? scheme.primaryContainer
                  : scheme.surfaceContainerHigh,
              borderRadius: BorderRadius.circular(a.bubble).copyWith(
                bottomRight: mine ? const Radius.circular(4) : null,
                bottomLeft: mine ? null : const Radius.circular(4),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (m.quote != null)
                  Container(
                    margin: const EdgeInsets.only(bottom: 5),
                    padding: const EdgeInsets.only(left: 8),
                    decoration: BoxDecoration(
                      border: Border(
                        left: BorderSide(width: 2, color: scheme.primary),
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
                  EmojiText(m.text, size: a.font, color: fg),
                if (m.mediaPath != null)
                  TextButton.icon(
                    onPressed: () => viewFile(m.mediaPath!),
                    icon: const Icon(CupertinoIcons.doc),
                    label: Text(
                      p.basename(m.mediaPath!),
                      overflow: TextOverflow.ellipsis,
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
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      MaterialLocalizations.of(context).formatTimeOfDay(
                        TimeOfDay.fromDateTime(time),
                        alwaysUse24HourFormat: true,
                      ),
                      style: TextStyle(fontSize: 11, color: fg),
                    ),
                    if (mine && !widget.chat.isSelf) ...[
                      const SizedBox(width: 4),
                      Icon(
                        m.isRead
                            ? CupertinoIcons.check_mark_circled
                            : CupertinoIcons.checkmark,
                        size: 12,
                        color: fg,
                        semanticLabel: m.isRead ? 'Прочитано' : 'Отправлено',
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.chat;
    return Scaffold(
      appBar: pingrBar(
        context,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(c.title, maxLines: 1, overflow: TextOverflow.ellipsis),
            ValueListenableBuilder<int>(
              valueListenable: s.presence,
              builder: (_, __, ___) => Text(
                c.isSelf
                    ? 'Личные заметки'
                    : s.typing(c.peerId, c.id)
                    ? 'Печатает…'
                    : s.online(c.peerId)
                    ? 'В сети'
                    : 'Не в сети',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
          ],
        ),
        actions: [
          action(
            'Сменить профиль',
            CupertinoIcons.person_2,
            () => accounts(context),
          ),
        ],
      ),
      body: SafeArea(
        child: bounded(
          Column(
            children: [
              Expanded(
                child: loading
                    ? const Center(child: CircularProgressIndicator())
                    : error != null
                    ? Center(
                        child: TextButton(
                          onPressed: reload,
                          child: const Text('Повторить загрузку'),
                        ),
                      )
                    : rows.isEmpty
                    ? Center(
                        child: Text(
                          c.isSelf
                              ? 'Сохраните первую заметку'
                              : 'Напишите первое сообщение',
                        ),
                      )
                    : ListView.builder(
                        reverse: true,
                        controller: scroll,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        itemCount: rows.length,
                        itemBuilder: (_, i) => bubble(rows[i]),
                      ),
              ),
              const Divider(height: 1, thickness: .5),
              if (reply != null)
                ListTile(
                  dense: true,
                  leading: const Icon(CupertinoIcons.reply),
                  title: Text(
                    reply!.text.isEmpty ? 'Вложение' : reply!.text,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: action(
                    'Убрать цитату',
                    CupertinoIcons.xmark,
                    sending ? null : () => setState(() => reply = null),
                  ),
                ),
              if (attachment != null)
                ListTile(
                  dense: true,
                  leading: const Icon(CupertinoIcons.paperclip),
                  title: Text(
                    p.basename(attachment!),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: action(
                    'Убрать файл',
                    CupertinoIcons.xmark,
                    sending ? null : () => setState(() => attachment = null),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
                child: Row(
                  children: [
                    action(
                      'Прикрепить файл',
                      CupertinoIcons.paperclip,
                      sending ? null : pick,
                    ),
                    Expanded(
                      child: TextField(
                        controller: input,
                        focusNode: focus,
                        enabled: !sending,
                        minLines: 1,
                        maxLines: 5,
                        onChanged: (v) => s.edit(actor, c.id, v),
                        decoration: InputDecoration(
                          hintText: 'Сообщение',
                          suffixIcon: action(
                            'Эмодзи',
                            CupertinoIcons.smiley,
                            sending ? null : chooseEmoji,
                          ),
                        ),
                      ),
                    ),
                    action(
                      'Отправить',
                      CupertinoIcons.paperplane,
                      sending ? null : send,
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

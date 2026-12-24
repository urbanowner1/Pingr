import '../data/media_files.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../data/media_filename.dart';
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:url_launcher/url_launcher.dart';
import '../data/chat_store.dart';
import '../data/models.dart';
import 'shared.dart';

bool isPhoto(String? path) => [
  '.jpg',
  '.jpeg',
  '.png',
  '.webp',
  '.gif',
  '.bmp',
].contains(p.extension(path ?? '').toLowerCase());
bool isVoice(String? path) =>
    p.basename(path ?? '').startsWith('pingr-voice-') &&
    p.extension(path ?? '').toLowerCase() == '.wav';
List<String> messageLinks(String text) => RegExp(r'https?://[^\s<>]+')
    .allMatches(text)
    .map((m) => m.group(0)!.replaceFirst(RegExp(r'[.,!?;)]+$'), ''))
    .toList();
String audioTime(Duration d) =>
    '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

/// PCM16 RIFF chunks are read rather than assuming the encoder's header size.
class VoiceWave {
  final List<double> bars;
  final Duration duration;
  VoiceWave(this.bars, this.duration);
  static VoiceWave parse(Uint8List bytes) {
    final b = ByteData.sublistView(bytes);
    if (bytes.length < 12 ||
        String.fromCharCodes(bytes.take(4)) != 'RIFF' ||
        String.fromCharCodes(bytes.sublist(8, 12)) != 'WAVE')
      throw const FormatException('Некорректная запись');
    int channels = 1, rate = 16000, bits = 16, format = 1, start = 0, size = 0;
    for (int at = 12; at + 8 <= bytes.length;) {
      final name = String.fromCharCodes(bytes.sublist(at, at + 4));
      final length = b.getUint32(at + 4, Endian.little), body = at + 8;
      if (body + length > bytes.length) break;
      if (name == 'fmt ' && length >= 16) {
        format = b.getUint16(body, Endian.little);
        channels = b.getUint16(body + 2, Endian.little);
        rate = b.getUint32(body + 4, Endian.little);
        bits = b.getUint16(body + 14, Endian.little);
      }
      if (name == 'data') {
        start = body;
        size = length;
      }
      at = body + length + (length % 2);
    }
    if (format != 1 || bits != 16 || channels < 1 || rate < 1 || size < 2)
      throw const FormatException('Неподдерживаемый формат записи');
    final samples = size ~/ 2;
    final bars = List<double>.generate(48, (i) {
      final from = samples * i ~/ 48, to = samples * (i + 1) ~/ 48;
      double peak = 0;
      for (int n = from; n < to; n += math.max(1, (to - from) ~/ 100)) {
        peak = math.max(
          peak,
          b.getInt16(start + n * 2, Endian.little).abs() / 32768,
        );
      }
      return math.sqrt(peak).clamp(.06, 1);
    });
    return VoiceWave(
      bars,
      Duration(milliseconds: samples * 1000 ~/ (rate * channels)),
    );
  }
}

class WavePainter extends CustomPainter {
  final List<double> bars;
  final double progress;
  final Color color;
  WavePainter(this.bars, this.progress, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width / math.max(1, bars.length);
    for (var i = 0; i < bars.length; i++) {
      final height = math.max(2.0, bars[i] * size.height);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            i * width,
            (size.height - height) / 2,
            math.max(1, width - 2),
            height,
          ),
          const Radius.circular(2),
        ),
        Paint()
          ..color = color.withValues(
            alpha: i / bars.length <= progress ? 1 : .35,
          ),
      );
    }
  }

  @override
  bool shouldRepaint(covariant WavePainter old) =>
      old.progress != progress || old.bars != bars || old.color != color;
}

AudioPlayer? _currentVoicePlayer;

class VoicePlayer extends StatefulWidget {
  final ChatStore store;
  final String path;
  final Color color;
  final String? localPath;
  final bool autoLoad;
  const VoicePlayer({
    super.key,
    required this.store,
    required this.path,
    required this.color,
    this.localPath,
    this.autoLoad = false,
  });
  @override
  State<VoicePlayer> createState() => _VoicePlayerState();
}

class _VoicePlayerState extends State<VoicePlayer> {
  AudioPlayer? player;
  Future<File>? loading;
  VoiceWave? wave;
  Duration position = Duration.zero;
  bool playing = false, busy = false;
  double speed = 1;
  final subscriptions = <StreamSubscription>[];
  @override
  void initState() {
    super.initState();
    unawaited(_warm());
  }

  @override
  void didUpdateWidget(VoicePlayer old) {
    super.didUpdateWidget(old);
    if (!old.autoLoad && widget.autoLoad) unawaited(_warm());
  }

  Future<void> _warm() async {
    try {
      if (widget.localPath != null || widget.autoLoad) {
        await load();
      } else {
        final file = await widget.store.cachedAttachment(widget.path);
        if (file != null) {
          final value = VoiceWave.parse(await file.readAsBytes());
          if (mounted) setState(() => wave = value);
        }
      }
    } catch (_) {}
  }

  Future<File> load() => loading ??=
      (widget.localPath == null
              ? widget.store.attachment(widget.path)
              : Future.value(mediaFile(widget.localPath!)))
          .then((f) async {
            final next = VoiceWave.parse(await f.readAsBytes());
            if (mounted) setState(() => wave = next);
            return f;
          })
          .catchError((Object e) {
            loading = null;
            throw e;
          });
  Future<void> toggle() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (player == null) {
        final next = AudioPlayer();
        player = next;
        subscriptions.add(
          next.onPositionChanged.listen((p) {
            if (mounted) setState(() => position = p);
          }),
        );
        subscriptions.add(
          next.onPlayerStateChanged.listen((s) {
            if (mounted) setState(() => playing = s == PlayerState.playing);
          }),
        );
        subscriptions.add(
          next.onPlayerComplete.listen((_) {
            if (mounted) setState(() => position = Duration.zero);
          }),
        );
      }
      if (playing) {
        await player!.pause();
      } else {
        final file = await load();
        if (!mounted) return;
        if (_currentVoicePlayer != null &&
            !identical(_currentVoicePlayer, player))
          await _currentVoicePlayer!.pause();
        _currentVoicePlayer = player;
        if (player!.state == PlayerState.paused) {
          await player!.resume();
        } else {
          await player!.play(kIsWeb
              ? BytesSource(await file.readAsBytes(), mimeType: 'audio/wav')
              : DeviceFileSource(file.path));
        }
        await player!.setPlaybackRate(speed);
      }
    } catch (e) {
      if (mounted) report(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    for (final s in subscriptions) {
      s.cancel();
    }
    if (identical(_currentVoicePlayer, player)) _currentVoicePlayer = null;
    player?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 245,
    child: Row(
      children: [
        IconButton(
          tooltip: playing ? 'Пауза' : 'Слушать голосовое',
          onPressed: busy ? null : toggle,
          icon: busy
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Icon(
                  playing
                      ? CupertinoIcons.pause_fill
                      : CupertinoIcons.play_fill,
                  color: widget.color,
                  size: 22,
                ),
        ),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GestureDetector(
                onTapUp: wave == null
                    ? null
                    : (d) async {
                        final box = context.findRenderObject() as RenderBox?;
                        final fraction =
                            (d.localPosition.dx /
                                    math.max(1, (box?.size.width ?? 245) - 105))
                                .clamp(0.0, 1.0);
                        await player?.seek(
                          Duration(
                            milliseconds:
                                (wave!.duration.inMilliseconds * fraction)
                                    .round(),
                          ),
                        );
                      },
                child: SizedBox(
                  height: 29,
                  width: double.infinity,
                  child: CustomPaint(
                    painter: WavePainter(
                      wave?.bars ?? List.filled(48, .15),
                      wave == null || wave!.duration.inMilliseconds == 0
                          ? 0
                          : position.inMilliseconds /
                                wave!.duration.inMilliseconds,
                      widget.color,
                    ),
                  ),
                ),
              ),
              Text(
                wave == null
                    ? 'Голосовое · нажмите ▶'
                    : '${audioTime(position)} / ${audioTime(wave!.duration)}',
                style: TextStyle(fontSize: 10, color: widget.color),
              ),
            ],
          ),
        ),
        TextButton(
          onPressed: () async {
            final speeds = [.75, 1.0, 1.25, 1.5, 2.0];
            final next = speeds[(speeds.indexOf(speed) + 1) % speeds.length];
            try {
              await player?.setPlaybackRate(next);
              if (mounted) setState(() => speed = next);
            } catch (e) {
              if (mounted) report(context, e);
            }
          },
          child: Text(
            '${speed == 1
                ? '1'
                : speed == 2
                ? '2'
                : '1.5'}×',
            style: TextStyle(color: widget.color, fontSize: 11),
          ),
        ),
      ],
    ),
  );
}

class PhotoViewer extends StatefulWidget {
  final ChatStore store;
  final List<Message> photos;
  final int initial;
  const PhotoViewer({
    super.key,
    required this.store,
    required this.photos,
    required this.initial,
  });
  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  late final PageController page = PageController(initialPage: widget.initial);
  late int index = widget.initial;
  final Map<int, Future<File>> files = {};
  @override
  void dispose() {
    page.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    appBar: AppBar(
      backgroundColor: Colors.black,
      foregroundColor: Colors.white,
      title: Text('${index + 1} / ${widget.photos.length}'),
    ),
    body: Stack(
      children: [
        PageView.builder(
          controller: page,
          onPageChanged: (i) => setState(() => index = i),
          itemCount: widget.photos.length,
          itemBuilder: (_, i) => FutureBuilder<File>(
            future: files.putIfAbsent(
              i,
              () => widget.store.attachment(widget.photos[i].mediaPath!),
            ),
            builder: (_, snap) => snap.hasError
                ? Center(
                    child: TextButton(
                      onPressed: () => setState(() => files.remove(i)),
                      child: const Text('Повторить загрузку'),
                    ),
                  )
                : snap.hasData
                ? InteractiveViewer(
                    minScale: 1,
                    maxScale: 6,
                    child: Center(
                      child: Image(image: mediaImage(snap.data!),
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const Text(
                          'Не удалось прочитать изображение',
                          style: TextStyle(color: Colors.white),
                        ),
                      ),
                    ),
                  )
                : const Center(child: CircularProgressIndicator()),
          ),
        ),
        if (index > 0)
          Align(
            alignment: Alignment.centerLeft,
            child: IconButton.filledTonal(
              tooltip: 'Предыдущее фото',
              onPressed: () => page.previousPage(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
              ),
              icon: const Icon(CupertinoIcons.chevron_left),
            ),
          ),
        if (index < widget.photos.length - 1)
          Align(
            alignment: Alignment.centerRight,
            child: IconButton.filledTonal(
              tooltip: 'Следующее фото',
              onPressed: () => page.nextPage(
                duration: const Duration(milliseconds: 200),
                curve: Curves.easeOut,
              ),
              icon: const Icon(CupertinoIcons.chevron_right),
            ),
          ),
      ],
    ),
  );
}

class MediaGallery extends StatefulWidget {
  final ChatStore store;
  final int chat, actor;
  final Future<void> Function(String) openFile;
  const MediaGallery({
    super.key,
    required this.store,
    required this.chat,
    required this.actor,
    required this.openFile,
  });
  @override
  State<MediaGallery> createState() => _MediaGalleryState();
}

class _MediaGalleryState extends State<MediaGallery> {
  late Future<List<Message>> future = widget.store.mediaMessages(
    widget.chat,
    widget.actor,
  );
  final Map<int, Future<File>> thumbs = {};
  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: Scaffold(
      appBar: AppBar(
        title: const Text('Вложения диалога'),
        bottom: const TabBar(
          tabs: [
            Tab(text: 'Фото'),
            Tab(text: 'Файлы'),
            Tab(text: 'Ссылки'),
          ],
        ),
      ),
      body: FutureBuilder<List<Message>>(
        future: future,
        builder: (context, snap) {
          if (snap.hasError)
            return Center(
              child: TextButton(
                onPressed: () => setState(
                  () => future = widget.store.mediaMessages(
                    widget.chat,
                    widget.actor,
                  ),
                ),
                child: const Text('Повторить загрузку'),
              ),
            );
          if (!snap.hasData)
            return const Center(child: CircularProgressIndicator());
          final photos = snap.data!.where((m) => isPhoto(m.mediaPath)).toList();
          final files = snap.data!
              .where((m) => m.mediaPath != null && !isPhoto(m.mediaPath))
              .toList();
          final links = [for (final m in snap.data!) ...messageLinks(m.text)];
          Widget empty() => const Center(child: Text('Пока пусто'));
          return TabBarView(
            children: [
              photos.isEmpty
                  ? empty()
                  : GridView.builder(
                      padding: const EdgeInsets.all(12),
                      gridDelegate:
                          const SliverGridDelegateWithMaxCrossAxisExtent(
                            maxCrossAxisExtent: 180,
                            crossAxisSpacing: 8,
                            mainAxisSpacing: 8,
                          ),
                      itemCount: photos.length,
                      itemBuilder: (_, i) => InkWell(
                        onTap: () => Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => PhotoViewer(
                              store: widget.store,
                              photos: photos,
                              initial: i,
                            ),
                          ),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: FutureBuilder<File>(
                            future: thumbs.putIfAbsent(
                              photos[i].id,
                              () =>
                                  widget.store.attachment(photos[i].mediaPath!),
                            ),
                            builder: (_, s) => s.hasData
                                ? Image(image: ResizeImage(mediaImage(s.data!), width: 360),
                                    fit: BoxFit.cover,

                                    errorBuilder: (_, __, ___) =>
                                        const Icon(CupertinoIcons.photo),
                                  )
                                : const Center(
                                    child: Icon(CupertinoIcons.photo),
                                  ),
                          ),
                        ),
                      ),
                    ),
              files.isEmpty
                  ? empty()
                  : ListView(
                      children: [
                        for (final m in files)
                          ListTile(
                            leading: Icon(
                              isVoice(m.mediaPath)
                                  ? CupertinoIcons.mic
                                  : CupertinoIcons.doc,
                            ),
                            title: Text(attachmentName(m.mediaPath!)),
                            onTap: () => widget.openFile(m.mediaPath!),
                          ),
                      ],
                    ),
              links.isEmpty
                  ? empty()
                  : ListView(
                      children: [
                        for (final link in links)
                          ListTile(
                            leading: const Icon(CupertinoIcons.link),
                            title: Text(link),
                            onTap: () async {
                              try {
                                if (!await launchUrl(
                                  Uri.parse(link),
                                  mode: LaunchMode.externalApplication,
                                ))
                                  throw const FormatException(
                                    'Не удалось открыть ссылку',
                                  );
                              } catch (e) {
                                if (context.mounted) report(context, e);
                              }
                            },
                          ),
                      ],
                    ),
            ],
          );
        },
      ),
    ),
  );
}

class PhotoAttachment extends StatefulWidget {
  final ChatStore store;
  final String path;
  final bool autoLoad;
  final VoidCallback open;
  const PhotoAttachment({
    super.key,
    required this.store,
    required this.path,
    required this.autoLoad,
    required this.open,
  });
  @override
  State<PhotoAttachment> createState() => _PhotoAttachmentState();
}

class _PhotoAttachmentState extends State<PhotoAttachment> {
  late Future<File?> future = widget.autoLoad
      ? widget.store.attachment(widget.path)
      : widget.store.cachedAttachment(widget.path);
  @override
  void didUpdateWidget(PhotoAttachment old) {
    super.didUpdateWidget(old);
    if (old.autoLoad != widget.autoLoad)
      future = widget.autoLoad
          ? widget.store.attachment(widget.path)
          : widget.store.cachedAttachment(widget.path);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<File?>(
    future: future,
    builder: (context, snapshot) => snapshot.hasData
        ? Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 4),
            child: InkWell(
              onTap: widget.open,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Image(image: ResizeImage(mediaImage(snapshot.data!), width: 480),
                  width: 240,
                  height: 160,

                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
              ),
            ),
          )
        : const SizedBox.shrink(),
  );
}

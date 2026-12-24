import '../data/media_files.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import '../data/session.dart';
import 'shared.dart';

class ChatWallpaperScreen extends StatefulWidget {
  final int chat;
  const ChatWallpaperScreen({super.key, required this.chat});
  @override
  State<ChatWallpaperScreen> createState() => _ChatWallpaperState();
}

class _ChatWallpaperState extends State<ChatWallpaperScreen> {
  bool busy = false;
  @override
  Widget build(BuildContext context) {
    final s = Scope.of(context);
    final path = s.option('wallpaper-${widget.chat}', ''),
        dim = s.option<num>('dim-${widget.chat}', .25).toDouble();
    return Scaffold(
      appBar: AppBar(title: const Text('Фон этого чата')),
      body: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: SizedBox(
              height: 260,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (path.isNotEmpty && mediaFile(path).existsSync())
                    Image(
                      image: mediaImage(mediaFile(path)),
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          const ColoredBox(color: Color(0xff112747)),
                    )
                  else
                    const ColoredBox(color: Color(0xff112747)),
                  ColoredBox(color: Colors.black.withValues(alpha: dim)),
                  const Center(
                    child: Card(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: Text('Так будет выглядеть фон'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 20),
          FilledButton.icon(
            onPressed: busy
                ? null
                : () async {
                    try {
                      final result = await FilePicker.platform.pickFiles(
                        type: FileType.image,
                        withData: kIsWeb,
                      );
                      if (result == null) return;
                      final picked = result.files.single;
                      final source = kIsWeb ? picked.name : picked.path;
                      if (source == null) return;
                      if (picked.size > 20 * 1024 * 1024)
                        throw const FormatException(
                          'Изображение должно быть не больше 20 МБ',
                        );
                      setState(() => busy = true);
                      final target = mediaFile(
                        p.join(
                          s.store.root.path,
                          'wallpapers',
                          '${s.active!.id}',
                          '${widget.chat}${p.extension(source)}',
                        ),
                      );
                      await target.parent.create(recursive: true);
                      if (kIsWeb) {
                        final bytes = picked.bytes;
                        if (bytes == null) throw const FormatException('Не удалось прочитать фото');
                        await target.writeAsBytes(bytes);
                      } else {
                        await mediaFile(source).copy(target.path);
                      }
                      await s.setOption(
                        'wallpaper-${widget.chat}',
                        target.path,
                      );
                      if (mounted) setState(() {});
                    } catch (e) {
                      if (context.mounted) report(context, e);
                    } finally {
                      if (mounted) setState(() => busy = false);
                    }
                  },
            icon: const Icon(CupertinoIcons.photo),
            label: const Text('Выбрать изображение'),
          ),
          const SizedBox(height: 20),
          Text('Затемнение ${(dim * 100).round()}%'),
          Slider(
            value: dim,
            min: 0,
            max: .8,
            divisions: 16,
            onChanged: (v) {
              s.chatState['option-dim-${widget.chat}'] = v;
              setState(() {});
            },
            onChangeEnd: (v) => s.setOption('dim-${widget.chat}', v),
          ),
          TextButton(
            onPressed: () async {
              await s.setOption('wallpaper-${widget.chat}', '');
              await s.setOption('dim-${widget.chat}', .25);
              if (mounted) setState(() {});
            },
            child: const Text('Вернуть общий фон'),
          ),
        ],
      ),
    );
  }
}

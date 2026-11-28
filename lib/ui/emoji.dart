import 'dart:ui' as ui;
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'emoji_index.dart';

const reactionEmojis = ['😊', '😂', '😍', '😮', '😢', '❤️'];
final _lookup = {
  for (final e in emojiTiles.entries) e.key.replaceAll('\uFE0F', ''): e.value,
};
int? emojiTile(String glyph) =>
    glyph.contains('\uFE0E') ? null : _lookup[glyph.replaceAll('\uFE0F', '')];
bool emojiOnly(String value) {
  final glyphs = value.characters.toList();
  return glyphs.isNotEmpty &&
      glyphs.length <= 3 &&
      glyphs.every((g) => emojiTile(g) != null);
}

Future<ui.Image>? _atlas;
ui.Image? _atlasImage;
Future<ui.Image> _loadAtlas() => _atlas ??= () async {
  final data = await rootBundle.load('assets/emoji/fluent.png');
  final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
  final frame = await codec.getNextFrame();
  codec.dispose();
  _atlasImage = frame.image;
  return frame.image;
}();

class EmojiGlyph extends StatelessWidget {
  final String glyph;
  final double size;
  const EmojiGlyph(this.glyph, {super.key, this.size = 24});
  @override
  Widget build(BuildContext context) {
    final tile = emojiTile(glyph);
    if (tile == null) return Text(glyph, style: TextStyle(fontSize: size));
    return Semantics(
      label: glyph,
      image: true,
      child: SizedBox.square(
        dimension: size,
        child: FutureBuilder<ui.Image>(
          future: _loadAtlas(),
          initialData: _atlasImage,
          builder: (_, snapshot) => snapshot.hasData
              ? CustomPaint(painter: _EmojiPainter(snapshot.data!, tile))
              : snapshot.hasError
              ? Text(glyph, style: TextStyle(fontSize: size))
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}

class _EmojiPainter extends CustomPainter {
  final ui.Image atlas;
  final int tile;
  _EmojiPainter(this.atlas, this.tile);
  @override
  void paint(Canvas canvas, Size size) {
    final source = Rect.fromLTWH(
      (tile % emojiAtlasColumns) * emojiTileSize,
      (tile ~/ emojiAtlasColumns) * emojiTileSize,
      emojiTileSize,
      emojiTileSize,
    );
    canvas.drawImageRect(
      atlas,
      source,
      Offset.zero & size,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_EmojiPainter old) =>
      atlas != old.atlas || tile != old.tile;
}

/// Parse whole Unicode graphemes: ZWJ families and skin tones must never be
/// split into unrelated icons. Unsupported sequences use the platform font.
class EmojiText extends StatelessWidget {
  final String value;
  final double size;
  final FontWeight? weight;
  final Color? color;
  final int? maxLines;
  final TextOverflow? overflow;
  const EmojiText(
    this.value, {
    super.key,
    this.size = 16,
    this.color,
    this.weight,
    this.maxLines,
    this.overflow,
  });
  @override
  Widget build(BuildContext context) {
    final spans = <InlineSpan>[];
    var text = StringBuffer();
    void flush() {
      if (text.isNotEmpty) spans.add(TextSpan(text: text.toString()));
      text = StringBuffer();
    }

    for (final glyph in value.characters) {
      if (emojiTile(glyph) == null) {
        text.write(glyph);
      } else {
        flush();
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: EmojiGlyph(glyph, size: size * 1.25),
          ),
        );
      }
    }
    flush();
    return Text.rich(
      TextSpan(children: spans),
      maxLines: maxLines,
      overflow: overflow,
      style: TextStyle(
        fontSize: size,
        height: 1.35,
        color: color,
        fontWeight: weight,
      ),
    );
  }
}

class EmojiPicker extends StatefulWidget {
  const EmojiPicker({super.key});
  @override
  State<EmojiPicker> createState() => _EmojiPickerState();
}

class _EmojiPickerState extends State<EmojiPicker> {
  String query = '';
  @override
  Widget build(BuildContext context) {
    final values = emojiTiles.keys
        .where(
          (g) =>
              query.isEmpty ||
              g.contains(query) ||
              emojiNames[g]!.contains(query.toLowerCase()),
        )
        .toList();
    return SafeArea(
      child: SizedBox(
        height: 380,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 12, 8),
              child: Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Эмодзи',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Закрыть',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(CupertinoIcons.xmark, size: 18),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                onChanged: (v) => setState(() => query = v.trim()),
                decoration: const InputDecoration(
                  hintText: 'Поиск по эмодзи или названию на английском',
                  prefixIcon: Icon(CupertinoIcons.search, size: 18),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 52,
                  mainAxisSpacing: 4,
                  crossAxisSpacing: 4,
                ),
                itemCount: values.length,
                itemBuilder: (_, i) => IconButton(
                  tooltip: emojiNames[values[i]],
                  onPressed: () => Navigator.pop(context, values[i]),
                  icon: EmojiGlyph(values[i], size: 30),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

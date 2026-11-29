import 'dart:ui' as ui;
import 'dart:math' as math;
import 'package:flutter/rendering.dart';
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

final _atlasFutures = <int, Future<ui.Image>>{};
final _atlasImages = <int, ui.Image>{};
Future<ui.Image> _loadAtlas(int page) =>
    _atlasFutures.putIfAbsent(page, () async {
      final data = await rootBundle.load('assets/emoji/apple-$page.png');
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      final frame = await codec.getNextFrame();
      codec.dispose();
      _atlasImages[page] = frame.image;
      return frame.image;
    });
Rect _sourceRect(int tile) {
  final local = tile % emojiTilesPerPage;
  return Rect.fromLTWH(
    (local % emojiAtlasColumns) * emojiTileSize,
    (local ~/ emojiAtlasColumns) * emojiTileSize,
    emojiTileSize,
    emojiTileSize,
  );
}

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
          future: _loadAtlas(tile ~/ emojiTilesPerPage),
          initialData: _atlasImages[tile ~/ emojiTilesPerPage],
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
    final source = _sourceRect(tile);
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
              emojiNames[g]!.contains(query.toLowerCase()) ||
              (emojiGroups[g] ?? '').toLowerCase().contains(
                query.toLowerCase(),
              ),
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

/// Preserve every source character and UTF-16 offset for native editing.
class EmojiEditingController extends TextEditingController {
  void refreshEmoji() => notifyListeners();
  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final spans = <InlineSpan>[];
    var offset = 0;
    for (final glyph in text.characters) {
      final tile = emojiTile(glyph), range = value.composing;
      final composing =
          withComposing &&
          range.isValid &&
          !range.isCollapsed &&
          offset < range.end &&
          offset + glyph.length > range.start;
      spans.add(
        TextSpan(
          text: glyph,
          style: composing
              ? const TextStyle(decoration: TextDecoration.underline)
              : tile != null &&
                    _atlasImages.containsKey(tile ~/ emojiTilesPerPage)
              ? const TextStyle(
                  color: Colors.transparent,
                  fontFamily: 'Segoe UI Emoji',
                  fontFamilyFallback: ['Noto Color Emoji', 'Apple Color Emoji'],
                )
              : null,
        ),
      );
      offset += glyph.length;
    }
    return TextSpan(style: style, children: spans);
  }
}

class EmojiInput extends StatefulWidget {
  final EmojiEditingController controller;
  final Widget Function(GlobalKey fieldKey) builder;
  const EmojiInput({
    super.key,
    required this.controller,
    required this.builder,
  });
  @override
  State<EmojiInput> createState() => _EmojiInputState();
}

class _EmojiInputState extends State<EmojiInput> {
  final fieldKey = GlobalKey();
  final requested = <int>{};
  bool scheduled = false;
  RenderEditable? render;
  late final painter = _EmojiInputPainter(widget.controller);
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(changed);
    changed();
  }

  void changed() {
    if (!mounted) return;
    for (final glyph in widget.controller.text.characters) {
      final tile = emojiTile(glyph);
      if (tile == null) continue;
      final page = tile ~/ emojiTilesPerPage;
      if (requested.add(page))
        _loadAtlas(page).then((_) {
          if (mounted) widget.controller.refreshEmoji();
        }, onError: (Object _) {});
    }
    if (!scheduled) {
      scheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        scheduled = false;
        if (!mounted) return;
        EditableTextState? editable;
        void visit(Element e) {
          if (e is StatefulElement && e.state is EditableTextState)
            editable = e.state as EditableTextState;
          else
            e.visitChildElements(visit);
        }

        final context = fieldKey.currentContext;
        if (context is Element) visit(context);
        final target = editable?.renderEditable;
        if (target != null && target.attached) {
          render = target;
          if (!identical(target.foregroundPainter, painter))
            painter.previous = target.foregroundPainter;
          target.foregroundPainter = painter;
          painter.changed();
        }
      });
    }
    painter.changed();
  }

  @override
  void dispose() {
    widget.controller.removeListener(changed);
    if (render?.attached == true &&
        identical(render!.foregroundPainter, painter))
      render!.foregroundPainter = painter.previous;
    painter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    changed();
    return widget.builder(fieldKey);
  }
}

class _EmojiInputPainter extends RenderEditablePainter {
  final EmojiEditingController controller;
  RenderEditablePainter? previous;
  _EmojiInputPainter(this.controller);
  void changed() => notifyListeners();
  @override
  bool shouldRepaint(RenderEditablePainter? oldDelegate) => true;
  @override
  void paint(Canvas canvas, Size size, RenderEditable renderEditable) {
    previous?.paint(canvas, size, renderEditable);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    var offset = 0;
    for (final glyph in controller.text.characters) {
      final end = offset + glyph.length,
          tile = emojiTile(glyph),
          range = controller.value.composing;
      final composing =
          range.isValid &&
          !range.isCollapsed &&
          offset < range.end &&
          end > range.start;
      final atlas = tile == null
          ? null
          : _atlasImages[tile ~/ emojiTilesPerPage];
      if (atlas != null && !composing) {
        final boxes = renderEditable.getBoxesForSelection(
          TextSelection(baseOffset: offset, extentOffset: end),
        );
        if (boxes.isNotEmpty) {
          final rect = boxes
              .map((b) => b.toRect())
              .reduce((a, b) => a.expandToInclude(b));
          final side = math.min(rect.width, rect.height);
          canvas.drawImageRect(
            atlas,
            _sourceRect(tile!),
            Rect.fromCenter(center: rect.center, width: side, height: side),
            Paint()..filterQuality = FilterQuality.medium,
          );
        }
      }
      offset = end;
    }
    canvas.restore();
  }
}

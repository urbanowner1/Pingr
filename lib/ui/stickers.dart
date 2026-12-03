import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import '../data/stickers.dart';

class StickerImage extends StatelessWidget {
  final PingrSticker sticker;
  final double size;
  const StickerImage(this.sticker, {super.key, this.size = 176});
  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Стикер: ${sticker.label}',
    image: true,
    child: SizedBox.square(
      dimension: size,
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: size * 3,
          maxWidth: size * 3,
          minHeight: size * 2,
          maxHeight: size * 2,
          child: Transform.translate(
            offset: Offset(
              -(sticker.tile % 3) * size,
              -(sticker.tile ~/ 3) * size,
            ),
            child: Image.asset(
              'assets/stickers/pingr-cats.png',
              width: size * 3,
              height: size * 2,
              fit: BoxFit.fill,
              excludeFromSemantics: true,
            ),
          ),
        ),
      ),
    ),
  );
}

class StickerPicker extends StatelessWidget {
  const StickerPicker({super.key});
  @override
  Widget build(BuildContext context) => SafeArea(
    child: SizedBox(
      height: 340,
      child: Column(
        children: [
          const ListTile(
            leading: Icon(CupertinoIcons.square_favorites),
            title: Text('Стикеры'),
            subtitle: Text('Сапфировые коты · Ryadom'),
          ),
          Expanded(
            child: GridView.count(
              crossAxisCount: 3,
              childAspectRatio: 1.15,
              children: [
                for (final sticker in starterStickers)
                  Tooltip(
                    message: sticker.label,
                    child: InkWell(
                      onTap: () => Navigator.pop(context, sticker),
                      child: Center(child: StickerImage(sticker, size: 96)),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

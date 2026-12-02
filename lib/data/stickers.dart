class PingrSticker {
  final String id, label;
  final int tile;
  const PingrSticker(this.id, this.label, this.tile);
  String get message => '[pingr-sticker:v1:$id]';
}

const starterStickers = [
  PingrSticker('cats_hello', 'Привет!', 0),
  PingrSticker('cats_love', 'Люблю', 1),
  PingrSticker('cats_laugh', 'Ха-ха', 2),
  PingrSticker('cats_yes', 'Отлично!', 3),
  PingrSticker('cats_cry', 'Грустно', 4),
  PingrSticker('cats_sleep', 'Спокойной ночи', 5),
];
PingrSticker? stickerFromText(String text) {
  for (final s in starterStickers) {
    if (text == s.message) return s;
  }
  return null;
}

String stickerLabel(String text) {
  final sticker = stickerFromText(text);
  return sticker == null ? text : 'Стикер · ${sticker.label}';
}

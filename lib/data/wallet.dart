/// Wallet, shop and premium state for the currency layer.
///
/// All shapes mirror the JSON produced by migration 009:
///   pingr_wallet, pingr_wallet_history, pingr_star_packs,
///   pingr_shop, pingr_inventory, pingr_stars_create_payment.
library;

int _asInt(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
double _asDouble(Object? v) =>
    v is num ? v.toDouble() : double.tryParse('$v') ?? 0;
bool _asBool(Object? v) => v == true || v == 1 || v == 'true';
DateTime? _asDate(Object? v) =>
    v is String && v.isNotEmpty ? DateTime.tryParse(v)?.toLocal() : null;

/// Баланс пользователя: две валюты и премиум-подписка.
class Wallet {
  final int coins;
  final int stars;
  final bool premium;
  final DateTime? premiumUntil;
  final DateTime? updatedAt;

  const Wallet({
    this.coins = 0,
    this.stars = 0,
    this.premium = false,
    this.premiumUntil,
    this.updatedAt,
  });

  Wallet.from(Map data)
    : coins = _asInt(data['coins']),
      stars = _asInt(data['stars']),
      premium = _asBool(data['premium']),
      premiumUntil = _asDate(data['premium_until']),
      updatedAt = _asDate(data['updated_at']);

  static const Wallet empty = Wallet();

  bool canPay(String currency, int price) =>
      currency == 'coins' ? coins >= price : stars >= price;

  int balance(String currency) => currency == 'coins' ? coins : stars;
}

/// Одна строка журнала движений валюты.
class WalletEntry {
  final int id;
  final String currency;
  final int delta;
  final String reason;
  final String? refId;
  final DateTime? createdAt;

  WalletEntry.from(Map data)
    : id = _asInt(data['id']),
      currency = data['currency'] as String? ?? 'coins',
      delta = _asInt(data['delta']),
      reason = data['reason'] as String? ?? '',
      refId = data['ref_id'] as String?,
      createdAt = _asDate(data['created_at']);

  bool get isIncome => delta > 0;
}

/// Пакет кубков для покупки за рубли.
class StarPack {
  final String id;
  final String title;
  final int stars;
  final int bonusStars;
  final double priceRub;
  final int sortOrder;

  StarPack.from(Map data)
    : id = data['id'] as String,
      title = data['title'] as String? ?? '',
      stars = _asInt(data['stars']),
      bonusStars = _asInt(data['bonus_stars']),
      priceRub = _asDouble(data['price_rub']),
      sortOrder = _asInt(data['sort_order']);

  int get totalStars => stars + bonusStars;
}

/// Позиция магазина: NFT, стикерпак или косметика.
class ShopItem {
  final String id;
  final String kind; // nft | sticker | cosmetic
  final String slot; // '' | frame | badge | name | banner
  final String title;
  final String description;
  final String currency; // coins | stars
  final int price;
  final int? uniqueSupply;
  final bool premiumOnly;
  final Map payload;
  final int sold;

  ShopItem.from(Map data)
    : id = data['id'] as String,
      kind = data['kind'] as String? ?? 'cosmetic',
      slot = data['slot'] as String? ?? '',
      title = data['title'] as String? ?? '',
      description = data['description'] as String? ?? '',
      currency = data['currency'] as String? ?? 'coins',
      price = _asInt(data['price']),
      uniqueSupply = data['unique_supply'] == null
          ? null
          : _asInt(data['unique_supply']),
      premiumOnly = _asBool(data['premium_only']),
      payload = (data['payload'] as Map?) ?? const {},
      sold = _asInt(data['sold']);

  bool get soldOut => uniqueSupply != null && sold >= uniqueSupply!;
}

/// Приобретённый предмет в инвентаре.
class InventoryItem {
  final int id;
  final String itemId;
  final int? serial;
  final bool equipped;
  final String acquiredVia;
  final int? fromUser;
  final DateTime? acquiredAt;
  final String kind;
  final String slot;
  final String title;
  final Map payload;

  InventoryItem.from(Map data)
    : id = _asInt(data['id']),
      itemId = data['item_id'] as String,
      serial = data['serial'] == null ? null : _asInt(data['serial']),
      equipped = _asBool(data['equipped']),
      acquiredVia = data['acquired_via'] as String? ?? 'shop',
      fromUser = data['from_user'] == null ? null : _asInt(data['from_user']),
      acquiredAt = _asDate(data['acquired_at']),
      kind = data['kind'] as String? ?? 'cosmetic',
      slot = data['slot'] as String? ?? '',
      title = data['title'] as String? ?? '',
      payload = (data['payload'] as Map?) ?? const {};
}

/// Подарок: валюта или предмет, отправленный другому (или себе).
class Gift {
  final int id;
  final int senderId;
  final int recipientId;
  final bool toSelf;
  final String kind; // coins | stars | item
  final int amount;
  final String? itemId;
  final String message;
  final DateTime? createdAt;
  final String direction; // in | out

  Gift.from(Map data)
    : id = _asInt(data['id']),
      senderId = _asInt(data['sender_id']),
      recipientId = _asInt(data['recipient_id']),
      toSelf = _asBool(data['to_self']),
      kind = data['kind'] as String? ?? 'coins',
      amount = _asInt(data['amount']),
      itemId = data['item_id'] as String?,
      message = data['message'] as String? ?? '',
      createdAt = _asDate(data['created_at']),
      direction = data['direction'] as String? ?? 'in';

  bool get isOutgoing => direction == 'out';
}

/// Результат создания платежа: id, пакет и ссылка на оплату.
class PaymentIntent {
  final int paymentId;
  final String packId;
  final int stars;
  final double amountRub;
  final String checkoutUrl;

  PaymentIntent.from(Map data)
    : paymentId = _asInt(data['payment_id']),
      packId = data['pack_id'] as String? ?? '',
      stars = _asInt(data['stars']),
      amountRub = _asDouble(data['amount_rub']),
      checkoutUrl = data['checkout_url'] as String? ?? '';

  const PaymentIntent._raw(
    this.paymentId,
    this.packId,
    this.stars,
    this.amountRub,
    this.checkoutUrl,
  );

  PaymentIntent copyWithCheckoutUrl(String url) => PaymentIntent._raw(
    paymentId,
    packId,
    stars,
    amountRub,
    url,
  );
}

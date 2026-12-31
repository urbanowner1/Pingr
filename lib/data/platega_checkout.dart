/// The wire request is exactly one server-owned pack ID OR one custom amount.
/// Counts and the displayed price are for checking the quote, not authorising it.
class CubeOrder {
  final String? packId;
  final int? customAmount;
  final int stars;
  final int kopecks;

  CubeOrder.pack(String id, this.stars, this.kopecks)
    : packId = id,
      customAmount = null {
    if (id.isEmpty || stars < 1 || kopecks < 1 || kopecks > 1000000) {
      throw const FormatException('Пакет недоступен');
    }
  }

  CubeOrder.custom(int amount)
    : packId = null,
      customAmount = amount,
      stars = amount,
      kopecks = amount * 100 {
    if (amount < 1 || amount > 10000) {
      throw const FormatException('Введите целое число от 1 до 10 000');
    }
  }

  Map<String, Object> get body =>
      packId != null ? {'pack_id': packId!} : {'amount_rub': customAmount!};

  String get price => formatKopecks(kopecks);
}

String formatKopecks(int n) => n % 100 == 0
    ? '${n ~/ 100} ₽'
    : '${n ~/ 100},${(n % 100).toString().padLeft(2, '0')} ₽';

/// Platega assigns a different payment-form host per merchant. Only use this
/// with a checkout_url returned by our authenticated create-payment endpoint.
/// Never launch a URL from a return parameter, a push, or a cached history row.
Uri checkoutUri(Object? raw) {
  const invalid = FormatException(
    'Сервер вернул некорректную ссылку на оплату',
  );
  if (raw is! String ||
      raw.length > 4096 ||
      !raw.startsWith('https://') ||
      RegExp(r'[\s\\\x00-\x1f\x7f]').hasMatch(raw)) {
    throw invalid;
  }
  final uri = Uri.tryParse(raw);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.authority.contains('@') ||
      (uri.hasPort && uri.port != 443))
    throw invalid;
  final host = uri.host;
  // Accept an ordinary DNS name, not localhost, IP literals or a single label.
  if (!RegExp(
        r'^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z][a-z0-9-]{1,62}$',
      ).hasMatch(host) ||
      host.length > 253 ||
      host.endsWith('.localhost') ||
      host.endsWith('.local') ||
      host.endsWith('.internal'))
    throw invalid;
  return uri;
}

class CubeCheckout {
  final int id;
  final Uri url;
  const CubeCheckout._(this.id, this.url);

  factory CubeCheckout.fromReply(Object? data, CubeOrder order) {
    if (data is! Map ||
        data['payment_id'] is! int ||
        (data['payment_id'] as int) <= 0 ||
        data['stars'] is! int ||
        data['stars'] != order.stars) {
      throw const FormatException('Данные счёта изменились. Обновите каталог.');
    }
    final amount = moneyKopecks(data['amount_rub']);
    if (amount != order.kopecks) {
      throw const FormatException('Цена изменилась. Обновите каталог.');
    }
    return CubeCheckout._(
      data['payment_id'] as int,
      checkoutUri(data['checkout_url']),
    );
  }
}

int? moneyKopecks(Object? amount) {
  final parts = RegExp(r'^(\d{1,5})(?:\.(\d{1,2})0*)?$').firstMatch('$amount');
  return parts == null
      ? null
      : int.parse(parts[1]!) * 100 +
            int.parse((parts[2] ?? '').padRight(2, '0'));
}

class CubePayment {
  final int id, stars, kopecks;
  final String status;
  const CubePayment(this.id, this.stars, this.kopecks, this.status);

  static CubePayment? parse(Object? row) {
    if (row is! Map ||
        row['id'] is! int ||
        row['stars'] is! int ||
        row['status'] is! String)
      return null;
    final amount = moneyKopecks(row['amount_rub']);
    return amount == null
        ? null
        : CubePayment(
            row['id'] as int,
            row['stars'] as int,
            amount,
            row['status'] as String,
          );
  }

  /// A confirmed or terminal provider status stops the client poll. It never
  /// changes the local balance or creates another invoice.
  bool get isFinal => const {
    'succeeded', 'failed', 'canceled', 'cancelled', 'expired', 'refunded', 'review',
  }.contains(status);

  String get label => switch (status) {
    'succeeded' => 'Оплачено, кубки начислены',
    'canceled' || 'cancelled' || 'expired' => 'Отменён',
    'failed' => 'Не оплачен',
    'refunded' => 'Возврат',
    'review' => 'На проверке',
    'pending' || 'creating' || 'waiting' => 'Ожидает подтверждения',
    _ => 'Статус уточняется',
  };
}

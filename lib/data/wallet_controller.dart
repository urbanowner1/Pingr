import 'platega_checkout.dart';
import 'package:flutter/foundation.dart';
import 'cloud_store.dart';
import 'wallet.dart';
import 'models.dart';
import 'validation.dart';

/// Кошелёк, магазин и премиум поверх RPC из миграции 009.
///
/// Все изменения баланса делает сервер: клиент только вызывает функции,
/// поэтому здесь нет локального изменения `coins`/`stars` после покупки —
/// состояние перечитывается через [refresh].
class WalletController extends ChangeNotifier {
  final CloudStore cloud;

  WalletController(this.cloud) {
    cloud.addSessionListener(_reset);
  }

  Wallet wallet = Wallet.empty;
  bool hasBalance = false;
  String? balanceError;

  bool get balanceNeedsSync => !hasBalance || balanceError != null;
  String get purchasedBalanceText {
    if (!hasBalance) {
      return balanceError == null ? 'Баланс загружается…' : 'Баланс недоступен';
    }
    final label = loading || balanceError != null ? 'Последний баланс' : 'Баланс';
    return '$label: ${wallet.stars} кубков';
  }
  List<WalletEntry> history = const [];
  List<CubePayment> payments = const [];
  List<StarPack> packs = const [];
  List<ShopItem> shop = const [];
  List<InventoryItem> inventory = const [];

  bool loading = false;
  bool _disposed = false;
  String? error;
  String? shopError;
  int _refreshVersion = 0;
  Future<({int balance, List<CubePayment> payments})>? _paymentRead;


  void _reset() {
    _refreshVersion++;
    _paymentRead = null;
    loading = false;
    shopError = null;
    wallet = Wallet.empty;
    hasBalance = false;
    balanceError = null;
    history = const [];
    payments = const [];
    packs = const [];
    shop = const [];
    inventory = const [];
    error = null;
    if (!_disposed) notifyListeners();
  }

  bool get signedIn => cloud.signedIn;

  Future<T> _call<T>(Future<T> Function() body) async {
    if (!signedIn) {
      throw const FormatException('Войдите в облачный профиль');
    }
    return body();
  }

  Future<void> refresh() async {
    if (!signedIn) {
      _reset();
      return;
    }
    final version = ++_refreshVersion;
    loading = true;
    shopError = null;
    error = null;
    if (!_disposed) notifyListeners();

    Future<void> load(String rpc, void Function(dynamic) apply,
        {Map<String, dynamic>? args}) async {
      try {
        final rows = args == null
            ? await cloud.featureRpc(rpc)
            : await cloud.featureRpc(rpc, args);
        if (_disposed || version != _refreshVersion) return;
        apply(rows);
      } catch (e) {
        if (_disposed || version != _refreshVersion) return;
        if (rpc == 'wallet') {
          balanceError = 'Не удалось получить баланс. Повторяем автоматически.';
        } else if (rpc == 'shop') {
          shopError = 'Не удалось загрузить товары';
        } else {
          error ??= '$e';
        }
      }
      if (!_disposed && version == _refreshVersion) notifyListeners();
    }

    Future<void> loadPaymentSummary() async {
      // Read payment status before the wallet: once a payment is reported as
      // succeeded, a later wallet read sees the same committed credit.
      await load('payments', (rows) => payments = _list(rows)
          .map(CubePayment.parse).whereType<CubePayment>().toList(),
          args: {'p_limit': 50});
      if (_disposed || version != _refreshVersion) return;
      await load('wallet', (rows) {
        final next = Wallet.from(_map(rows));
        wallet = next;
        hasBalance = true;
        balanceError = null;
      });
    }

    await Future.wait([
      loadPaymentSummary(),
      load('wallet_history',
          (rows) => history = _list(rows).map((e) => WalletEntry.from(_map(e))).toList(),
          args: {'p_limit': 50}),
      load('star_packs',
          (rows) => packs = _list(rows).map((e) => StarPack.from(_map(e))).toList()),
      load('shop',
          (rows) => shop = _list(rows).map((e) => ShopItem.from(_map(e))).toList()),
      load('inventory',
          (rows) => inventory = _list(rows).map((e) => InventoryItem.from(_map(e))).toList()),
    ]);
    if (!_disposed && version == _refreshVersion) {
      loading = false;
      notifyListeners();
    }
  }

  /// Read only the state affected by a payment. Concurrent checkout/account
  /// polling shares this request; no client operation can credit a balance.
  Future<({int balance, List<CubePayment> payments})> refreshPaymentState() async {
    final actor = cloud.actor;
    if (_disposed || actor == null || !signedIn) {
      throw const FormatException('Войдите в облачный профиль');
    }
    final existing = _paymentRead;
    if (existing != null) return existing;
    if (loading) {
      // The initial full wallet refresh already reads these same RPCs.
      // Let the caller's paced retry wait for it rather than overlap.
      throw const FormatException('Кошелёк загружается');
    }
    final version = _refreshVersion;
    void ensureAccount() {
      if (_disposed || !signedIn || cloud.actor != actor ||
          version != _refreshVersion) {
        throw const FormatException('Состояние кошелька изменилось');
      }
    }
    Future<({int balance, List<CubePayment> payments})> read() async {
      final rows = await cloud.cubePayments(actor);
      ensureAccount();
      final Wallet next;
      try {
        next = Wallet.from(_map(await cloud.featureRpc('wallet')));
      } catch (_) {
        ensureAccount();
        payments = rows;
        balanceError = 'Не удалось получить баланс. Повторяем автоматически.';
        notifyListeners();
        rethrow;
      }
      ensureAccount();
      wallet = next;
      hasBalance = true;
      balanceError = null;
      payments = rows;
      notifyListeners();
      try {
        final movements = await cloud.featureRpc('wallet_history', {'p_limit': 50});
        ensureAccount();
        if (movements is List) {
          history = movements.map((e) => WalletEntry.from(_map(e))).toList();
          notifyListeners();
        }
      } catch (_) {
        ensureAccount();
        // Keep the freshly verified wallet and payment status if this
        // independent ledger read fails.
      }
      return (balance: next.stars, payments: rows);
    }
    final task = read();
    _paymentRead = task;
    try {
      return await task;
    } finally {
      if (identical(_paymentRead, task)) _paymentRead = null;
    }
  }

  Future<void> loadHistory({int limit = 50}) async {
    final rows = await _call(
      () => cloud.featureRpc('wallet_history', {'p_limit': limit}),
    );
    history = _list(rows).map((e) => WalletEntry.from(_map(e))).toList();
    if (!_disposed) notifyListeners();
  }

  Future<void> buyItem(String itemId) async {
    await _call(() => cloud.featureRpc('buy', {'p_item': itemId}));
    await refresh();
  }

  Future<void> equip(String itemId) async {
    await _call(() => cloud.featureRpc('equip', {'p_item': itemId}));
    await refresh();
  }

  Future<void> unequip(String slot) async {
    await _call(() => cloud.featureRpc('unequip', {'p_slot': slot}));
    await refresh();
  }

  Future<void> buyPremium() async {
    await _call(() => cloud.featureRpc('premium_buy'));
    await refresh();
  }

  Future<User> giftRecipient(String username) async {
    final name = normalizedUsername(username);
    final error = validateUsername(name);
    if (error != null) throw FormatException(error);
    final actor = cloud.actor;
    final matches = await _call(() => cloud.findUsers(name));
    if (_disposed || actor == null || cloud.actor != actor) {
      throw const FormatException('Аккаунт изменился. Откройте подарки снова.');
    }
    for (final user in matches) {
      if (user.username == name) return user;
    }
    throw FormatException('Пользователь @$name не найден');
  }

  /// Подарок валютой (coins/stars) или предметом (NFT/стикер).
  ///
  /// `peer = 0` — подарок себе; для предмета `peer` обязателен.
  Future<void> sendGift({
    int peer = 0,
    required String kind,
    int amount = 0,
    String? itemId,
    String message = '',
  }) async {
    if (kind != 'coins' && kind != 'stars' && kind != 'item') {
      throw const FormatException('Неизвестный тип подарка');
    }
    await _call(
      () => cloud.featureRpc('gift', {
        'p_peer': peer,
        'p_kind': kind,
        'p_amount': amount,
        'p_item': itemId,
        'p_message': message,
      }),
    );
    await refresh();
  }

  /// Подарки: `in` — полученные, `out` — отправленные.
  Future<List<Gift>> gifts({String box = 'in', int limit = 50}) async {
    final rows = await _call(
      () => cloud.featureRpc('gifts', {'p_box': box, 'p_limit': limit}),
    );
    return _list(rows).map((e) => Gift.from(_map(e))).toList();
  }

  /// Косметика профиля для отображения рядом с именем.
  Future<Map> cosmetics(int userId) async {
    final res = await _call(
      () => cloud.featureRpc('profile_cosmetics', {'p_user': userId}),
    );
    return _map(res);
  }

  /// Начисление кубков за отправку сообщения в чат [chatId].
  ///
  /// [nonce] делает начисление идемпотентным; сервер сам ограничивает
  /// дневной лимит, поэтому повторные вызовы безопасны.
  Future<int> rewardCoins(int chatId, String nonce) async {
    if (!signedIn) return 0;
    final res = await cloud.featureRpc('coins_on_send', {
      'p_chat': chatId,
      'p_nonce': nonce,
    });
    final awarded = _asInt(res);
    if (awarded > 0) await refresh();
    return awarded;
  }

  @override
  void dispose() {
    _disposed = true;
    cloud.removeSessionListener(_reset);
    super.dispose();
  }
}

int _asInt(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;

Map _map(Object? value) => value is Map ? value : const <String, Object?>{};

List _list(Object? value) => value is List ? value : const [];

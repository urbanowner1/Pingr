import 'package:flutter/foundation.dart' show kIsWeb;
import '../data/platega_checkout.dart';
import 'cube_checkout_dialog.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import 'support_contacts.dart';

import '../data/cloud_store.dart';
import '../data/session.dart';
import '../data/wallet.dart';

class WebCheckout extends StatefulWidget {
  final String? selectedPack;
  final bool embedded;
  final Future<void> Function()? onWalletRefresh;
  final Future<CubeCheck> Function(int id)? onCheckPayment;
  const WebCheckout({super.key, this.selectedPack, this.embedded = false, this.onWalletRefresh, this.onCheckPayment});

  @override
  State<WebCheckout> createState() => _WebCheckoutState();
}

class _WebCheckoutState extends State<WebCheckout> {
  Future<List<StarPack>>? _catalogue;
  Future<List<ShopItem>>? _products;
  int? _customAmount;
  bool _customAmountEntered = false;

  Future<List<StarPack>> _load() async {
    final store = Scope.of(context).store;
    if (store is! CloudStore) throw StateError('Войдите в аккаунт Pingr');
    final rows = await store.featureRpc('star_packs');
    return (rows as List)
        .map((row) => StarPack.from(row as Map))
        .where((pack) => pack.priceRub > 0 && pack.priceRub <= 10000)
        .toList()
      ..sort((first, second) => first.priceRub.compareTo(second.priceRub));
  }

  Future<List<ShopItem>> _loadProducts() async {
    final store = Scope.of(context).store;
    if (store is! CloudStore) throw StateError('Войдите в аккаунт Pingr');
    final rows = await store.featureRpc('shop');
    return (rows as List)
        .map((row) => ShopItem.from(row as Map))
        .where((item) => item.currency == 'stars' && !item.soldOut)
        .toList();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _catalogue ??= _load();
    _products ??= _loadProducts();
  }

  String _price(StarPack pack) => '${pack.priceRub.toStringAsFixed(pack.priceRub % 1 == 0 ? 0 : 2).replaceAll('.', ',')} ₽';

  Future<void> _checkout(CubeOrder order) async {
    final session = Scope.of(context);
    final user = session.active;
    final store = session.store;
    if (user == null || store is! CloudStore || store.actor != user.id) return;
    bool sameAccount() => mounted && store.signedIn && store.actor == user.id && session.active?.id == user.id && identical(session.store, store);
    void requireAccount() {
      if (!sameAccount()) throw const FormatException('Аккаунт изменился. Откройте покупку заново.');
    }

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialog) => CubeCheckoutDialog(
        username: user.username,
        canCheck: sameAccount,
        order: order,
        documents: const _Policies(),
        create: () async {
          requireAccount();
          final result = await store.createCubeCheckout(user.id, order);
          requireAccount();
          return result;
        },
        open: (url, sameWindow) {
          requireAccount();
          return CubeCheckoutDialog.openForm(url, sameWindow);
        },
        check: (id) async {
          requireAccount();
          final delegated = widget.onCheckPayment;
          if (delegated != null) {
            final checked = await delegated(id);
            requireAccount();
            return checked;
          }
          final rows = await store.cubePayments(user.id);
          requireAccount();
          final balance = await store.featureRpc('wallet');
          requireAccount();
          if (balance is! Map) {
            throw const FormatException('Не удалось получить баланс');
          }
          final verified = Wallet.from(balance);
          final payment = rows.where((row) => row.id == id).firstOrNull;
          return (balance: verified.stars, payment: payment);
        },
      ),
    );
    if (sameAccount()) await widget.onWalletRefresh?.call();
  }

  @override
  Widget build(BuildContext context) {
    final user = Scope.of(context).active;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final content = LayoutBuilder(
      builder: (context, bounds) {
        final wide = bounds.maxWidth >= 700;
        final padding = wide ? 28.0 : 16.0;
        final width = (bounds.maxWidth - padding * 2).clamp(0, 1000).toDouble();
        return Center(
          child: SizedBox(
            width: width,
            child: FutureBuilder<List<StarPack>>(
              future: _catalogue,
              builder: (context, snapshot) {
                final packs = [...?snapshot.data];
                final index = packs.indexWhere((pack) => pack.id == widget.selectedPack);
                if (index > 0) packs.insert(0, packs.removeAt(index));
                return ListView(
                  padding: EdgeInsets.symmetric(vertical: padding),
                  children: [
                    Container(
                      padding: EdgeInsets.all(padding),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(24),
                        gradient: LinearGradient(
                          colors: [colors.surfaceContainerHigh, colors.primaryContainer.withValues(alpha: .36)],
                        ),
                        border: Border.all(color: colors.outlineVariant),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Пополнить баланс', style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700)),
                          const SizedBox(height: 8),
                          const Text('Кубки для подарков и премиум-функций. Разовая покупка без автопродления.'),
                          if (user != null) ...[
                            const SizedBox(height: 12),
                            Text('Получатель · @${user.username}', style: theme.textTheme.labelLarge),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    Card(
                      child: Padding(
                        padding: const EdgeInsets.all(18),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text('Своё количество', style: theme.textTheme.titleLarge),
                            const SizedBox(height: 4),
                            const Text('1 кубок = 1 ₽. От 1 до 10 000 кубков за покупку.'),
                            const SizedBox(height: 12),
                            TextField(
                              keyboardType: TextInputType.number,
                              decoration: InputDecoration(
                                labelText: 'Количество кубков',
                                hintText: 'Например, 21',
                                errorText: _customAmountEntered && _customAmount == null
                                    ? 'Введи целое число от 1 до 10 000'
                                    : null,
                              ),
                              onChanged: (value) {
                                final input = value.trim();
                                final quantity = RegExp(r'^[0-9]+$').hasMatch(input)
                                    ? int.tryParse(input) : null;
                                setState(() {
                                  _customAmountEntered = input.isNotEmpty;
                                  _customAmount = quantity != null && quantity >= 1 && quantity <= 10000
                                      ? quantity : null;
                                });
                              },
                            ),
                            const SizedBox(height: 12),
                            FilledButton(
                              onPressed: user == null || _customAmount == null
                                  ? null
                                  : () {
                                      final amount = _customAmount!;
                                      _checkout(CubeOrder.custom(amount));
                                    },
                              child: Text(_customAmount == null
                                  ? 'Купить через Platega'
                                  : 'Купить через Platega · $_customAmount ₽'),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 18),
                    if (snapshot.connectionState != ConnectionState.done)
                      const Center(child: CircularProgressIndicator())
                    else if (snapshot.hasError)
                      OutlinedButton(
                        onPressed: () => setState(() => _catalogue = _load()),
                        child: const Text('Не удалось загрузить тарифы. Повторить'),
                      )
                    else if (packs.isEmpty)
                      const Text('Сейчас нет доступных пакетов.')
                    else
                      Wrap(
                        spacing: 14,
                        runSpacing: 14,
                        children: [
                          for (final pack in packs)
                            SizedBox(
                              width: wide ? (width - 14) / 2 : width,
                              child: _PackCard(
                                pack: pack,
                                price: _price(pack),
                                selected: pack.id == widget.selectedPack,
                                onPay: user == null ? null : () => _checkout(CubeOrder.pack(pack.id, pack.totalStars, (pack.priceRub * 100).round())),
                              ),
                            ),
                        ],
                      ),
                    const SizedBox(height: 26),
                    Text('На что потратить кубки', style: theme.textTheme.titleLarge),
                    const SizedBox(height: 4),
                    Text('Товары из магазина Pingr', style: theme.textTheme.bodyMedium),
                    const SizedBox(height: 10),
                    FutureBuilder<List<ShopItem>>(
                      future: _products,
                      builder: (context, products) {
                        if (products.connectionState != ConnectionState.done) {
                          return const LinearProgressIndicator();
                        }
                        if (products.hasError) {
                          return OutlinedButton(
                            onPressed: () => setState(() => _products = _loadProducts()),
                            child: const Text('Не удалось загрузить товары. Повторить'),
                          );
                        }
                        final items = products.data ?? const <ShopItem>[];
                        if (items.isEmpty) return const Text('Сейчас нет товаров за купленные кубки.');
                        return Card(
                          child: Column(
                            children: [
                              for (final item in items)
                                ListTile(
                                  leading: const Icon(Icons.shopping_bag_outlined),
                                  title: Text(item.title.isEmpty ? item.id : item.title),
                                  subtitle: item.description.isEmpty && !item.premiumOnly
                                      ? null
                                      : Text([
                                          if (item.description.isNotEmpty) item.description,
                                          if (item.premiumOnly) 'Доступно с премиумом',
                                        ].join(' · ')),
                                  trailing: Text('${item.price} кубков', style: theme.textTheme.labelLarge),
                                ),
                            ],
                          ),
                        );
                      },
                    ),
                    if (kIsWeb && !widget.embedded) TextButton(
                      onPressed: () => launchUrl(Uri.https('web.pingr.pw', '/account/'), webOnlyWindowName: '_self'),
                      child: const Text('Личный кабинет → Магазин'),
                    ),
                    const SizedBox(height: 12),
                    const _Policies(),
                  ],
                );
              },
            ),
          ),
        );
      },
    );
    if (widget.embedded) return content;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Покупка кубков'),
        actions: [
          TextButton(
            onPressed: () => launchUrl(Uri.https('web.pingr.pw', '/account/'), webOnlyWindowName: '_self'),
            child: const Text('Личный кабинет'),
          ),
        ],
      ),
      body: content,
    );
  }
}

class _PackCard extends StatelessWidget {
  final StarPack pack;
  final String price;
  final bool selected;
  final VoidCallback? onPay;
  const _PackCard({required this.pack, required this.price, required this.selected, required this.onPay});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: colors.surfaceContainer,
        border: Border.all(color: selected ? colors.primary : colors.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: colors.primaryContainer, borderRadius: BorderRadius.circular(12)),
                child: Icon(Icons.emoji_events_outlined, color: colors.onPrimaryContainer),
              ),
              const SizedBox(width: 12),
              Expanded(child: Text('${pack.stars} кубков', style: theme.textTheme.titleMedium)),
              Text(price, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            pack.bonusStars > 0
                ? '+${pack.bonusStars} бонусом · всего ${pack.totalStars}'
                : 'Начислим ${pack.totalStars} кубков',
            style: TextStyle(color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
          FilledButton(onPressed: onPay, child: const Text('Купить через Platega')),
        ],
      ),
    );
  }
}

class _Policies extends StatelessWidget {
  const _Policies();

  @override
  Widget build(BuildContext context) => Wrap(
    children: [
      for (final (label, path) in const [
        ('Политика конфиденциальности', '/privacy.html'),
        ('Пользовательское соглашение', '/terms.html'),
      ])
        TextButton(onPressed: () => launchUrl(Uri.https('pingr.pw', path)), child: Text(label)),
      const SupportContacts(),
    ],
  );
}

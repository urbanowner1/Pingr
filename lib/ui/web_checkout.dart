import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../data/cloud_store.dart';
import '../data/session.dart';
import '../data/wallet.dart';

class WebCheckout extends StatefulWidget {
  final String? selectedPack;
  const WebCheckout({super.key, this.selectedPack});

  @override
  State<WebCheckout> createState() => _WebCheckoutState();
}

class _WebCheckoutState extends State<WebCheckout> {
  Future<List<StarPack>>? _catalogue;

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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _catalogue ??= _load();
  }

  String _price(StarPack pack) => '${pack.priceRub.toStringAsFixed(pack.priceRub % 1 == 0 ? 0 : 2).replaceAll('.', ',')} ₽';

  Future<void> _checkout(StarPack pack) async {
    final user = Scope.of(context).active;
    if (user == null) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Оплата через СБП'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Пакет: ${pack.totalStars} кубков'),
              Text('Получатель: @${user.username}'),
              Text('Итого: ${_price(pack)}'),
              const SizedBox(height: 12),
              const Text('Оплата временно недоступна. Деньги не списаны.'),
              const SizedBox(height: 12),
              const _Policies(),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Закрыть')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final user = Scope.of(context).active;
    final theme = Theme.of(context);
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
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: FutureBuilder<List<StarPack>>(
            future: _catalogue,
            builder: (context, snapshot) {
              final packs = snapshot.data ?? const <StarPack>[];
              return ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  Text('Выберите пакет кубков', style: theme.textTheme.headlineSmall),
                  if (user != null) Text('Кубки будут начислены на аккаунт @${user.username}.'),
                  const SizedBox(height: 8),
                  const Text('Кубки можно использовать для подарков и премиум-функций. Покупка разовая, без подписки и автопродления.'),
                  const SizedBox(height: 20),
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
                    for (final pack in packs)
                      Card(
                        elevation: pack.id == widget.selectedPack ? 3 : null,
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${pack.stars} кубков · ${_price(pack)}', style: theme.textTheme.titleLarge),
                              if (pack.bonusStars > 0) Text('Бонус: +${pack.bonusStars} кубков'),
                              Text('Будет начислено: ${pack.totalStars} кубков'),
                              const SizedBox(height: 10),
                              FilledButton(
                                onPressed: user == null ? null : () => _checkout(pack),
                                child: Text('Оплатить через СБП · ${_price(pack)}'),
                              ),
                            ],
                          ),
                        ),
                      ),
                  const SizedBox(height: 12),
                  const _Policies(),
                ],
              );
            },
          ),
        ),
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
        ('Поддержка', '/support.html'),
      ])
        TextButton(onPressed: () => launchUrl(Uri.https('pingr.pw', path)), child: Text(label)),
    ],
  );
}

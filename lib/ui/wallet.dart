import 'dart:async';
import 'cube_checkout_dialog.dart';
import '../data/platega_checkout.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/session.dart';
import '../data/wallet.dart';
import '../data/wallet_controller.dart';
import '../data/cloud_store.dart';
import 'shared.dart';
import 'profile_badge.dart';
import 'web_checkout.dart';
import 'user_profile.dart';
import '../data/models.dart';
import '../data/validation.dart';
import 'support_contacts.dart';

/// Экран кошелька: баланс, магазин кубков, товары, инвентарь, подарки.
///
/// Все суммы и списания выполняет сервер (RPC миграции 009); экран только
/// показывает состояние [WalletController] и вызывает его методы.
class WalletPage extends StatefulWidget {
  final String? giftRecipient;
  final bool startOnPacks;
  final bool webAccount;
  final String? selectedPack;
  const WalletPage({super.key, this.giftRecipient, this.startOnPacks = false, this.selectedPack, this.webAccount = false});

  @override
  State<WalletPage> createState() => _WalletPageState();
}

class _WalletPageState extends State<WalletPage>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final TabController _tabs = TabController(
    length: 6,
    vsync: this,
    initialIndex: widget.startOnPacks
        ? 1
        : widget.giftRecipient != null
            ? 4
            : widget.webAccount ? 2 : 0,
  );
  WalletController? _wallet;
  String? _error;
  bool _busy = false;
  bool _paymentChecking = false;
  bool _paymentPaused = false;
  Timer? _paymentTimer;
  int? _walletActor;
  Session? _session;
  Route<dynamic>? _route;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final session = Scope.of(context);
    final store = session.store;
    final actor = session.active?.id;
    _session = session;
    _route = ModalRoute.of(context);
    if (_wallet != null && identical(_wallet!.cloud, store) && _walletActor == actor) return;
    _paymentTimer?.cancel();
    _wallet?.removeListener(_onChange);
    _wallet?.dispose();
    _wallet = null;
    _walletActor = actor;
    if (store is! CloudStore || actor == null || store.actor != actor) {
      _error = 'Войдите в облачный профиль, чтобы открыть кошелёк';
      return;
    }
    final controller = WalletController(store);
    _wallet = controller;
    controller.addListener(_onChange);
    controller.refresh().catchError((Object e) {
      if (mounted && identical(_wallet, controller)) setState(() => _error = '$e');
    });
  }

  bool _sameAccount(WalletController controller) => mounted &&
      identical(_wallet, controller) &&
      identical(_session?.store, controller.cloud) &&
      _walletActor != null && _session?.active?.id == _walletActor &&
      controller.cloud.actor == _walletActor && controller.signedIn;

  bool get _hasPending => _wallet?.payments.any((p) =>
      const {'pending', 'creating', 'waiting'}.contains(p.status)) ?? false;

  bool get _needsBalanceSync => _wallet?.balanceNeedsSync ?? false;

  bool get _needsPaymentRefresh => _hasPending || _needsBalanceSync;

  void _schedulePayments({bool immediate = false, bool force = false}) {
    final c = _wallet;
    if (c == null || !_sameAccount(c) || _paymentPaused ||
        (!_needsPaymentRefresh && !force) || _paymentChecking || c.loading) {
      _paymentTimer?.cancel();
      return;
    }
    if (!immediate && (_paymentTimer?.isActive ?? false)) return;
    _paymentTimer?.cancel();
    _paymentTimer = Timer(immediate ? Duration.zero : const Duration(seconds: 5), () {
      _refreshPayments(c, force: force);
    });
  }

  Future<void> _refreshPayments(WalletController c, {bool force = false}) async {
    if (!_sameAccount(c) || _paymentPaused || _paymentChecking) return;
    if (_route?.isCurrent == false || _busy || c.loading) {
      _schedulePayments(force: force);
      return;
    }
    if (!_needsPaymentRefresh && !force) return;
    _paymentChecking = true;
    try {
      await c.refreshPaymentState();
    } catch (_) {
      // The next paced poll retries an unavailable server without creating
      // any new order or touching the wallet locally.
    } finally {
      _paymentChecking = false;
      if (mounted) _schedulePayments();
    }
  }

  Future<CubeCheck> _checkPayment(int id) async {
    final c = _wallet;
    if (c == null || !_sameAccount(c)) {
      throw const FormatException('Аккаунт изменился');
    }
    final result = await c.refreshPaymentState();
    if (!_sameAccount(c)) throw const FormatException('Аккаунт изменился');
    return (balance: result.balance, payment: result.payments.where((p) => p.id == id).firstOrNull);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _paymentPaused = state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached;
    if (_paymentPaused) {
      _paymentTimer?.cancel();
    } else if (state == AppLifecycleState.resumed) {
      _schedulePayments(immediate: true, force: true);
    }
  }

  void _onChange() {
    if (mounted) {
      setState(() => _error = null);
      _schedulePayments();
    }
  }

  @override
  void dispose() {
    _paymentTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _wallet?.removeListener(_onChange);
    _wallet?.dispose();
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function(WalletController c) action) async {
    final c = _wallet;
    if (c == null || _busy) return;
    setState(() => _busy = true);
    try {
      await action(c);
    } catch (e) {
      if (mounted) report(context, e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openAccountPage(String path) async {
    await launchUrl(Uri.base.resolve(path), webOnlyWindowName: '_self');
  }

  @override
  Widget build(BuildContext context) {
    final c = _wallet;
    final user = widget.webAccount ? Scope.of(context).active : null;
    return Scaffold(
      appBar: pingrBar(
        context,
        title: Text(widget.webAccount ? 'Личный кабинет' : 'Кошелёк'),
        actions: [
          IconButton(
            tooltip: 'Поддержка',
            icon: const Icon(Icons.help_outline),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => const AlertDialog(
                title: Text('Поддержка'),
                content: SupportContacts(),
              ),
            ),
          ),
          if (widget.webAccount)
            PopupMenuButton<String>(
              tooltip: 'Разделы Pingr',
              onSelected: _openAccountPage,
              itemBuilder: (_) => const [
                PopupMenuItem(value: '/chat/', child: Text('Чаты')),
                PopupMenuItem(value: '/downloads/', child: Text('Скачать Pingr')),
              ],
            ),
          IconButton(
            tooltip: 'Обновить',
            onPressed: c == null || _busy ? null : () => _run((x) => x.refresh()),
            icon: const Icon(CupertinoIcons.refresh),
          ),
        ],
      ),
      body: _error != null && c == null
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(_error!, textAlign: TextAlign.center),
              ),
            )
          : Column(
              children: [
                if (user != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
                    child: ProfileIdentityCard(user: user, compact: true),
                  ),
                if (widget.webAccount && c != null && c.payments.isNotEmpty)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.receipt_long_outlined),
                    title: Text('Заказ №${c.payments.first.id}: ${c.payments.first.label}'),
                    subtitle: Text(c.purchasedBalanceText +
                        (_needsPaymentRefresh || c.loading ? ' · Обновляется автоматически' : '')),
                    onTap: () => _tabs.animateTo(5),
                  ),
                if (c?.balanceError != null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(c!.balanceError!, textAlign: TextAlign.center),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(_error!, textAlign: TextAlign.center),
                  ),
                TabBar(
                  controller: _tabs,
                  isScrollable: true,
                  tabs: const [
                    Tab(text: 'Баланс'),
                    Tab(text: 'Кубки'),
                    Tab(text: 'Магазин'),
                    Tab(text: 'Инвентарь'),
                    Tab(text: 'Подарки'),
                    Tab(text: 'История'),
                  ],
                ),
                Expanded(
                  child: bounded(
                    TabBarView(
                      controller: _tabs,
                      children: [
                        _BalanceTab(
                          wallet: c,
                          busy: _busy,
                          onRefresh: () => _run((x) => x.refresh()),
                        ),
                        WebCheckout(
                          embedded: true,
                          selectedPack: widget.selectedPack,
                          onWalletRefresh: c?.refresh,
                          onCheckPayment: c == null ? null : _checkPayment,
                        ),
                        _ShopTab(
                          wallet: c,
                          busy: _busy,
                          onBuy: (item) => _run((x) => x.buyItem(item.id)),
                          onEquip: (item) => _run((x) => x.equip(item.id)),
                        ),
                        _InventoryTab(
                          wallet: c,
                          onEquip: (item) =>
                              _run((x) => x.equip(item.itemId)),
                        ),
                        _GiftsTab(wallet: c, busy: _busy, recipient: widget.giftRecipient),
                        _HistoryTab(wallet: c),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

class _BalanceTab extends StatelessWidget {
  final WalletController? wallet;
  final bool busy;
  final Future<void> Function() onRefresh;

  const _BalanceTab({
    required this.wallet,
    required this.busy,
    required this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final known = wallet?.hasBalance == true;
    final w = wallet?.wallet ?? Wallet.empty;
    final scheme = Theme.of(context).colorScheme;
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          _CurrencyCard(
            icon: CupertinoIcons.star_fill,
            color: const Color(0xFFD9A62E),
            title: 'Покупные кубки',
            value: known ? w.stars : null,
            subtitle: 'Покупаются за рубли, тратятся на подарки и премиум',
          ),
          const SizedBox(height: 12),
          _CurrencyCard(
            icon: CupertinoIcons.circle_grid_hex_fill,
            color: const Color(0xFF4C8BF5),
            title: 'Кубки за активность',
            value: known ? w.coins : null,
            subtitle: 'Начисляются за активность: пинги и streak',
          ),
          const SizedBox(height: 20),
          if (known) Card(
            child: ListTile(
              leading: Icon(
                w.premium
                    ? CupertinoIcons.checkmark_seal_fill
                    : CupertinoIcons.lock_fill,
                color: w.premium ? scheme.primary : scheme.onSurfaceVariant,
              ),
              title: Text(w.premium ? 'Премиум активен' : 'Премиум не активен'),
              subtitle: Text(
                w.premium
                    ? 'Действует до ${_formatDate(w.premiumUntil)}'
                    : 'Оформление профиля, бейджи и рамки — только для премиума',
              ),
            ),
          ),
          if (!known || wallet?.balanceError != null || wallet?.loading == true)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Text(wallet?.purchasedBalanceText ?? 'Баланс загружается…',
                  textAlign: TextAlign.center),
            ),
          if (busy) const Padding(
            padding: EdgeInsets.only(top: 20),
            child: Center(child: CupertinoActivityIndicator()),
          ),
        ],
      ),
    );
  }
}

class _CurrencyCard extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final int? value;
  final String subtitle;

  const _CurrencyCard({
    required this.icon,
    required this.color,
    required this.title,
    required this.value,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(18),
      child: Row(
        children: [
          CircleAvatar(
            radius: 22,
            backgroundColor: color.withValues(alpha: 0.15),
            child: Icon(icon, color: color),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            value == null ? '—' : '$value',
            style: Theme.of(context).textTheme.headlineSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    ),
  );
}

class _ShopTab extends StatelessWidget {
  final WalletController? wallet;
  final bool busy;
  final Future<void> Function(ShopItem item) onBuy;
  final Future<void> Function(ShopItem item) onEquip;

  const _ShopTab({
    required this.wallet,
    required this.busy,
    required this.onBuy,
    required this.onEquip,
  });

  @override
  Widget build(BuildContext context) {
    final items = wallet?.shop ?? const <ShopItem>[];
    if (items.isEmpty) {
      if (wallet?.shopError != null) {
        return Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(wallet!.shopError!),
              TextButton(onPressed: wallet!.refresh, child: const Text('Повторить')),
            ],
          ),
        );
      }
      if (wallet?.loading == true) {
        return const Center(child: CircularProgressIndicator());
      }
      return const Center(child: Text('Сейчас в магазине нет товаров'));
    }
    final owned = {for (final i in (wallet?.inventory ?? const <InventoryItem>[])) i.itemId};
    return ListView.separated(
      padding: const EdgeInsets.all(20),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, i) {
        final item = items[i];
        final inStock = owned.contains(item.id);
        final currency = item.currency == 'coins'
            ? 'кубков за активность'
            : 'покупных кубков';
        final price = '${item.price} $currency';
        return Card(
          child: ListTile(
            leading: Image.asset(
              'assets/shop/${item.id}.png',
              width: 40,
              height: 40,
              errorBuilder: (_, _, _) =>
                  const Icon(CupertinoIcons.gift_alt_fill),
            ),
            title: Text(item.title.isEmpty ? item.id : item.title),
            subtitle: Text(
              [
                item.kind == 'nft'
                    ? 'NFT · уникальный предмет'
                    : item.kind == 'sticker'
                        ? 'Стикерпак'
                        : 'Оформление профиля',
                price,
                if (item.premiumOnly) 'Только для премиума',
                if (item.soldOut) 'Распродано',
              ].join(' · '),
            ),
            trailing: inStock
                ? OutlinedButton(
                    onPressed: busy ? null : () => onEquip(item),
                    child: const Text('Надеть'),
                  )
                : FilledButton(
                    onPressed: busy || item.soldOut ? null : () => onBuy(item),
                    child: const Text('Купить'),
                  ),
          ),
        );
      },
    );
  }
}

class _InventoryTab extends StatelessWidget {
  final WalletController? wallet;
  final Future<void> Function(InventoryItem item) onEquip;

  const _InventoryTab({required this.wallet, required this.onEquip});

  @override
  Widget build(BuildContext context) {
    final items = wallet?.inventory ?? const <InventoryItem>[];
    if (items.isEmpty) {
      return const Center(child: Text('Инвентарь пуст'));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(20),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (context, i) {
        final item = items[i];
        return Card(
          child: ListTile(
            leading: Icon(
              item.equipped
                  ? CupertinoIcons.checkmark_seal_fill
                  : CupertinoIcons.square_stack_fill,
              color: item.equipped
                  ? Theme.of(context).colorScheme.primary
                  : null,
            ),
            title: Text(item.title.isEmpty ? item.itemId : item.title),
            subtitle: Text(
              [
                item.serial != null ? 'Сeрийный № ${item.serial}' : 'Предмет',
                if (item.fromUser != null) 'Подарок',
              ].join(' · '),
            ),
            trailing: item.equipped
                ? const Text('Надето')
                : TextButton(
                    onPressed: () => onEquip(item),
                    child: const Text('Надеть'),
                  ),
          ),
        );
      },
    );
  }
}

class _GiftsTab extends StatefulWidget {
  final WalletController? wallet;
  final bool busy;

  final String? recipient;
  const _GiftsTab({required this.wallet, required this.busy, this.recipient});

  @override
  State<_GiftsTab> createState() => _GiftsTabState();
}

class _GiftsTabState extends State<_GiftsTab> {
  List<Gift>? _rows;
  final _people = <int, User>{};
  bool _sending = false;
  int _loadVersion = 0;
  String _box = 'in';
  String? _error;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final c = widget.wallet;
    if (c == null) return;
    final load = ++_loadVersion;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await c.gifts(box: _box);
      List<User> people = const [];
      try { people = await c.cloud.users(); } catch (_) {}
      if (mounted && load == _loadVersion) setState(() {
        for (final user in people) {
          _people[user.id] = user;
        }
        _rows = rows;
      });
    } catch (e) {
      if (mounted && load == _loadVersion) setState(() => _error = '$e');
    } finally {
      if (mounted && load == _loadVersion) setState(() => _loading = false);
    }
  }

  Future<void> _send() async {
    final c = widget.wallet;
    if (c == null || widget.busy || _sending) return;
    setState(() => _sending = true);
    try {
      final draft = await showDialog<_GiftDraft>(
        context: context,
        builder: (_) => _GiftDialog(
          recipient: widget.recipient,
          items: c.inventory,
        ),
      );
      if (draft == null || !mounted) return;
      final recipient = draft.username == null
          ? null : await c.giftRecipient(draft.username!);
      if (!mounted || !identical(c, widget.wallet)) return;
      if (recipient != null) _people[recipient.id] = recipient;
      await c.sendGift(
        peer: recipient?.id ?? 0,
        kind: draft.kind,
        amount: draft.amount,
        itemId: draft.itemId,
        message: draft.message,
      );
      if (mounted) await _load();
    } catch (e) {
      if (mounted) report(context, e);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.wallet == null) {
      return const Center(child: Text('Войдите в облачный профиль'));
    }
    final rows = _rows;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Row(
            children: [
              SegmentedButton<String>(
                segments: const [
                  ButtonSegment(value: 'in', label: Text('Полученные')),
                  ButtonSegment(value: 'out', label: Text('Отправленные')),
                ],
                selected: {_box},
                onSelectionChanged: (s) {
                  setState(() => _box = s.first);
                  _load();
                },
              ),
              const Spacer(),
              FilledButton.tonalIcon(
                onPressed: widget.busy || _sending ? null : _send,
                icon: const Icon(CupertinoIcons.gift, size: 18),
                label: const Text('Подарить'),
              ),
            ],
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(_error!, textAlign: TextAlign.center),
          ),
        Expanded(
          child: _loading && rows == null
              ? const Center(child: CircularProgressIndicator())
              : rows == null || rows.isEmpty
              ? const Center(child: Text('Пока пусто'))
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: rows.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, i) {
                      final g = rows[i];
                      final icon = g.kind == 'item'
                          ? CupertinoIcons.cube_box
                          : g.kind == 'stars'
                          ? CupertinoIcons.star_fill
                          : CupertinoIcons.money_dollar_circle;
                      final unit = g.kind == 'stars'
                          ? 'кубков'
                          : g.kind == 'coins'
                          ? 'кубков'
                          : '';
                      final peer = _people[g.isOutgoing ? g.recipientId : g.senderId];
                      final username = peer == null ? null : '@${peer.username}';
                      final who = g.toSelf
                          ? 'себе'
                          : username == null
                          ? 'Профиль недоступен'
                          : g.isOutgoing ? 'для $username' : 'от $username';
                      return Card(
                        child: ListTile(
                          leading: Icon(icon),
                          title: Text(
                            g.kind == 'item'
                                ? 'Предмет ${g.itemId ?? ''}'
                                : '${g.amount} $unit',
                          ),
                          subtitle: Text(
                            [who, if (g.message.isNotEmpty) g.message].join(' · '),
                          ),
                          onTap: peer == null ? null : () => showPingrProfile(context, peer),
                          trailing: Text(_formatDate(g.createdAt)),
                        ),
                      );
                    },
                  ),
                ),
        ),
      ],
    );
  }
}

class _GiftDraft {
  final String? username, itemId;
  final String kind;
  final int amount;
  final String message;
  const _GiftDraft({
    required this.username,
    required this.itemId,
    required this.kind,
    required this.amount,
    required this.message,
  });
}

class _GiftDialog extends StatefulWidget {
  final String? recipient;
  final List<InventoryItem> items;
  const _GiftDialog({required this.recipient, required this.items});

  @override
  State<_GiftDialog> createState() => _GiftDialogState();
}

class _GiftDialogState extends State<_GiftDialog> {
  late final _peer = TextEditingController(text: widget.recipient == null ? null : '@${widget.recipient}');
  bool _self = false;
  String? _itemId;
  final _amount = TextEditingController(text: '10');
  final _message = TextEditingController();
  String _kind = 'coins';
  String? _error;

  @override
  void dispose() {
    _peer.dispose();
    _amount.dispose();
    _message.dispose();
    super.dispose();
  }

  void _submit() {
    final username = _self ? null : normalizedUsername(_peer.text);
    final invalid = username == null ? null : validateUsername(username);
    if (invalid != null) {
      setState(() => _error = invalid);
      return;
    }
    if (_kind == 'item' && _itemId == null) {
      setState(() => _error = 'Выберите предмет из инвентаря');
      return;
    }
    final amount = _kind == 'item' ? 0 : int.tryParse(_amount.text.trim()) ?? 0;
    if (_kind != 'item' && amount <= 0) {
      setState(() => _error = 'Укажите количество больше нуля');
      return;
    }
    Navigator.pop(
      context,
      _GiftDraft(
        username: username,
        itemId: _kind == 'item' ? _itemId : null,
        kind: _kind,
        amount: amount,
        message: _message.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Подарить'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              value: _kind,
              decoration: const InputDecoration(labelText: 'Что подарить'),
              items: const [
                DropdownMenuItem(value: 'coins', child: Text('Кубки')),
                DropdownMenuItem(value: 'stars', child: Text('Кубки')),
                DropdownMenuItem(value: 'item', child: Text('Предмет')),
              ],
              onChanged: (v) => setState(() {
                _kind = v ?? 'coins';
                if (_kind == 'item') _self = false;
              }),
            ),
            const SizedBox(height: 10),
            if (!_self)
              TextField(
                controller: _peer,
                decoration: const InputDecoration(
                  labelText: 'Юзернейм получателя',
                  hintText: '@username',
                ),
              ),
            if (_kind != 'item')
              CheckboxListTile(
                value: _self,
                onChanged: (value) => setState(() => _self = value ?? false),
                title: const Text('Подарить себе'),
              ),
            if (_kind == 'item')
              DropdownButtonFormField<String>(
                value: _itemId,
                decoration: const InputDecoration(labelText: 'Предмет из инвентаря'),
                items: [
                  for (final item in {for (final item in widget.items)
                    if (!item.equipped) item.itemId: item}.values)
                    DropdownMenuItem(value: item.itemId,
                      child: Text(item.title.isEmpty ? item.itemId : item.title)),
                ],
                onChanged: (value) => setState(() => _itemId = value),
              ),
            if (_kind != 'item') ...[
              const SizedBox(height: 10),
              TextField(
                controller: _amount,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Количество'),
              ),
            ],
            const SizedBox(height: 10),
            TextField(
              controller: _message,
              maxLength: 120,
              decoration: const InputDecoration(labelText: 'Сообщение'),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _error!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
                    fontSize: 12,
                  ),
                ),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Отмена'),
        ),
        FilledButton(onPressed: _submit, child: const Text('Подарить')),
      ],
    );
  }
}

class _HistoryTab extends StatelessWidget {
  final WalletController? wallet;

  const _HistoryTab({required this.wallet});

  @override
  Widget build(BuildContext context) {
    final rows = wallet?.history ?? const <WalletEntry>[];
    final payments = wallet?.payments ?? const <CubePayment>[];
    if (rows.isEmpty && payments.isEmpty) {
      return const Center(child: Text('Движений пока нет'));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(20),
      itemCount: payments.length + rows.length,
      separatorBuilder: (_, _) => const Divider(height: 1),
      itemBuilder: (context, i) {
        if (i < payments.length) {
          final payment = payments[i];
          return ListTile(
            leading: const Icon(Icons.receipt_long_outlined),
            title: Text('Заказ №${payment.id} · ${formatKopecks(payment.kopecks)}'),
            subtitle: Text(payment.label),
            trailing: Text('${payment.stars} кубков'),
          );
        }
        final e = rows[i - payments.length];
        final positive = e.delta >= 0;
        return ListTile(
          leading: Icon(
            positive ? CupertinoIcons.arrow_down_left : CupertinoIcons.arrow_up_right,
            color: positive ? Colors.green : Colors.redAccent,
          ),
          title: Text(e.reason),
          subtitle: Text(_formatDate(e.createdAt)),
          trailing: Text(
            '${positive ? '+' : ''}${e.delta} ${e.currency == 'coins' ? 'кубков' : '🏆'}',
            style: TextStyle(
              fontWeight: FontWeight.w600,
              color: positive ? Colors.green : Colors.redAccent,
            ),
          ),
        );
      },
    );
  }
}

String _formatDate(DateTime? d) {
  if (d == null) return '—';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(d.day)}.${two(d.month)}.${d.year} ${two(d.hour)}:${two(d.minute)}';
}

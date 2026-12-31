import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../data/platega_checkout.dart';

typedef CubeCheck = ({int balance, CubePayment? payment});

/// No network call or navigation when this dialog is shown. Both creation and
/// opening an external payment form require a separate explicit user gesture.
class CubeCheckoutDialog extends StatefulWidget {
  final CubeOrder order;
  final String username;
  final Future<CubeCheckout> Function() create;
  final Future<CubeCheck> Function(int id) check;
  final bool Function() canCheck;
  final Future<bool> Function(Uri url, bool sameWindow) open;
  final Widget documents;
  const CubeCheckoutDialog({
    super.key,
    required this.order,
    required this.username,
    required this.create,
    required this.check,
    required this.documents,
    this.open = openForm,
    this.canCheck = _always,
  });

  static bool _always() => true;

  static Future<bool> openForm(Uri url, bool sameWindow) => launchUrl(
    url,
    mode: kIsWeb ? LaunchMode.platformDefault : LaunchMode.externalApplication,
    webOnlyWindowName: sameWindow ? '_self' : '_blank',
  );

  @override
  State<CubeCheckoutDialog> createState() => _CubeCheckoutDialogState();
}

class _CubeCheckoutDialogState extends State<CubeCheckoutDialog>
    with WidgetsBindingObserver {
  CubeCheckout? _invoice;
  CubeCheck? _info;
  String? _error;
  bool _busy = false;
  bool _attempted = false;
  bool _checking = false;
  bool _paused = false;
  bool _accountChanged = false;
  Timer? _pollTimer;
  String? _statusError;


  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _paused = state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached;
    if (_paused) {
      _pollTimer?.cancel();
    } else if (state == AppLifecycleState.resumed) {
      _schedule(immediate: true);
    }
  }

  bool get _pending => _invoice != null &&
      !(_info?.payment?.isFinal ?? false) &&
      !_accountChanged;

  void _schedule({bool immediate = false}) {
    _pollTimer?.cancel();
    if (!mounted || !_pending || _checking || _paused) return;
    if (!widget.canCheck()) {
      setState(() {
        _accountChanged = true;
        _statusError = 'Аккаунт изменился. Откройте кошелёк заново.';
      });
      return;
    }
    _pollTimer = Timer(
      immediate ? Duration.zero : const Duration(seconds: 5),
      _check,
    );
  }

  Future<void> _act(Future<void> Function() task, String failure) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await task();
    } catch (e) {
      if (mounted)
        setState(
          () => _error = e is FormatException ? e.message.toString() : failure,
        );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _create() => _act(() async {
    _attempted = true;
    final result = await widget.create();
    if (mounted) {
      setState(() => _invoice = result);
      _schedule(immediate: true);
    }
  }, 'Не удалось создать счёт. Проверьте историю оплат в кошельке.');

  Future<void> _open(bool sameWindow) => _act(() async {
    if (!await widget.open(_invoice!.url, sameWindow) && mounted) {
      setState(
        () =>
            _error = 'Не удалось открыть форму. Откройте тот же счёт ещё раз.',
      );
    }
  }, 'Не удалось открыть форму оплаты.');

  Future<void> _check() async {
    if (!mounted || !_pending || _checking || _paused) return;
    if (!widget.canCheck()) {
      _schedule();
      return;
    }
    _checking = true;
    try {
      final result = await widget.check(_invoice!.id);
      if (mounted && widget.canCheck()) {
        setState(() {
          _info = result;
          _statusError = null;
        });
      }
    } catch (_) {
      if (mounted && widget.canCheck()) {
        setState(() {
          _statusError = 'Связь с сервером прервалась. Продолжаем проверку автоматически.';
        });
      }
    } finally {
      _checking = false;
      if (mounted) _schedule();
    }
  }

  @override
  Widget build(BuildContext context) {
    final invoice = _invoice;
    final payment = _info?.payment;
    final stillPayable = !_accountChanged &&
        (payment == null || payment.status == 'pending' || payment.status == 'waiting');
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: const Text('Покупка кубков'),
        content: SizedBox(
          width: 420,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Получатель: @${widget.username}'),
              Text('Будет начислено: ${widget.order.stars} кубков'),
              Text('Сумма заказа: ${widget.order.price}'),
              const SizedBox(height: 8),
              const Text(
                'Перед оплатой Platega покажет итоговую сумму с учётом возможной комиссии.',
              ),
              if (invoice != null) ...[
                const Divider(height: 24),
                Text('Заказ №${invoice.id}'),
                Text(
                  payment?.label ??
                      (_info == null
                          ? 'Ожидает подтверждения'
                          : 'Подтверждения пока нет'),
                ),
                if (_info != null)
                  Text('Баланс на сервере: ${_info!.balance} кубков'),
                if (_pending)
                  const Text('Статус и баланс обновляются автоматически.'),
                if (stillPayable)
                  const Text('Если деньги уже списаны, не платите повторно.'),
                if (_statusError != null) Text(_statusError!),

              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(_error!),
                ),
              const SizedBox(height: 8),
              widget.documents,
              const SizedBox(height: 8),
              if (_busy) const LinearProgressIndicator(),
              if (invoice == null && !_attempted)
                FilledButton(
                  onPressed: _busy ? null : _create,
                  child: const Text('Создать счёт'),
                ),
              if (invoice != null) ...[
                if (stillPayable)
                  FilledButton(
                    onPressed: _busy ? null : () => _open(false),
                    child: const Text('Перейти к оплате'),
                  ),
                if (stillPayable && kIsWeb)
                  TextButton(
                    onPressed: _busy ? null : () => _open(true),
                    child: const Text(
                      'Если форма не открылась: открыть в этой вкладке',
                    ),
                  ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.pop(context),
            child: const Text('Закрыть'),
          ),
        ],
      ),
    );
  }
}

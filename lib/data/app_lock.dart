import 'dart:convert';
import 'dart:math';
import 'package:cryptography/cryptography.dart';
import 'package:cryptography/helpers.dart';
import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';
import 'saved_sessions.dart';

/// Значения таймаута автоблокировки в минутах. 0 — блокировать сразу.
const appLockIdleChoices = <int>[0, 1, 5, 15, 30, 60];

/// A UI lock; OS secure storage continues to protect saved account credentials.
class AppLock extends ChangeNotifier {
  final CredentialVault vault;
  final LocalAuthentication biometrics;
  AppLock(this.vault, {LocalAuthentication? biometrics})
    : biometrics = biometrics ?? LocalAuthentication();
  static const key = 'pingr.app-lock.v1';
  static const int maxAttempts = 5;
  Map<String, dynamic> _data = {};
  bool locked = false, busy = false;
  DateTime _lastActivity = DateTime.now();

  bool get enabled => _data['hash'] is String;
  bool get biometricEnabled => _data['bio'] == true;

  /// Минуты бездействия до автоматической блокировки.
  int get idleMinutes {
    final value = _data['idle'];
    if (value is int && appLockIdleChoices.contains(value)) return value;
    return 5;
  }

  String get idleLabel => idleMinutes == 0 ? 'Сразу' : '$idleMinutes мин';

  int get attempts => _data['attempts'] as int? ?? 0;

  int get delaySeconds => max(
    0,
    (((_data['until'] as int? ?? 0) - DateTime.now().millisecondsSinceEpoch) /
            1000)
        .ceil(),
  );

  /// Сколько попыток осталось до временной блокировки ввода.
  int get attemptsLeft => max(0, maxAttempts - attempts);

  Future<void> load() async {
    final raw = await vault.read(key);
    if (raw != null) {
      try {
        _data = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      } catch (_) {
        throw const FormatException(
          'Не удалось прочитать блокировку приложения',
        );
      }
    }
    locked = enabled;
    _lastActivity = DateTime.now();
    notifyListeners();
  }

  Future<String> _hash(String pin, List<int> salt) async => base64Encode(
    await (await Pbkdf2(
          macAlgorithm: Hmac.sha256(),
          iterations: 210000,
          bits: 256,
        ).deriveKey(secretKey: SecretKey(utf8.encode(pin)), nonce: salt))
        .extractBytes(),
  );

  Future<void> configure(String pin) async {
    if (enabled && locked)
      throw const FormatException('Сначала разблокируйте приложение');
    if (!RegExp(r'^\d{6}$').hasMatch(pin))
      throw const FormatException('PIN должен содержать 6 цифр');
    final salt = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    final next = {
      'salt': base64Encode(salt),
      'hash': await _hash(pin, salt),
      'bio': false,
      'attempts': 0,
      'until': 0,
      'idle': idleMinutes,
    };
    await vault.write(key, jsonEncode(next));
    _data = next;
    locked = false;
    _lastActivity = DateTime.now();
    notifyListeners();
  }

  Future<void> changePin(String current, String pin) async {
    if (enabled && locked)
      throw const FormatException('Сначала разблокируйте приложение');
    if (enabled && !await verify(current))
      throw const FormatException('Неверный PIN');
    if (!RegExp(r'^\d{6}$').hasMatch(pin))
      throw const FormatException('PIN должен содержать 6 цифр');
    final salt = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    final next = {
      ..._data,
      'salt': base64Encode(salt),
      'hash': await _hash(pin, salt),
      'attempts': 0,
      'until': 0,
    };
    await vault.write(key, jsonEncode(next));
    _data = next;
    notifyListeners();
  }

  Future<bool> verify(String pin) async {
    if (!enabled) return true;
    if (busy || delaySeconds > 0) return false;
    busy = true;
    notifyListeners();
    try {
      final hash = await _hash(pin, base64Decode(_data['salt'] as String));
      final valid = constantTimeBytesEquality.equals(
        base64Decode(hash),
        base64Decode(_data['hash'] as String),
      );
      final tries = valid ? 0 : (_data['attempts'] as int? ?? 0) + 1;
      final next = {
        ..._data,
        'attempts': tries,
        'until': !valid && tries >= maxAttempts
            ? DateTime.now()
                  .add(
                    Duration(seconds: min(300, 30 * (tries - maxAttempts + 1))),
                  )
                  .millisecondsSinceEpoch
            : 0,
      };
      await vault.write(key, jsonEncode(next));
      _data = next;
      if (valid) {
        locked = false;
        _lastActivity = DateTime.now();
      }
      return valid;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<bool> unlockBiometric() async {
    if (!enabled || !biometricEnabled || busy || delaySeconds > 0) return false;
    busy = true;
    notifyListeners();
    try {
      final ok = await biometrics.authenticate(
        localizedReason: 'Разблокировать Ryadom',
        options: const AuthenticationOptions(stickyAuth: true),
      );
      if (ok) {
        locked = false;
        _lastActivity = DateTime.now();
        if ((_data['attempts'] as int? ?? 0) != 0 ||
            (_data['until'] as int? ?? 0) != 0) {
          final next = {..._data, 'attempts': 0, 'until': 0};
          await vault.write(key, jsonEncode(next));
          _data = next;
        }
      }
      return ok;
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  Future<bool> canUseBiometrics() async {
    try {
      return await biometrics.isDeviceSupported() &&
          await biometrics.canCheckBiometrics;
    } catch (_) {
      return false;
    }
  }

  Future<void> setBiometric(bool value) async {
    if (locked || !enabled) throw const FormatException('Сначала задайте PIN');
    if (value && !await biometrics.isDeviceSupported())
      throw const FormatException('Биометрия / Windows Hello недоступны');
    if (value &&
        !await biometrics.authenticate(
          localizedReason: 'Разрешить разблокировку Ryadom',
          options: const AuthenticationOptions(stickyAuth: true),
        ))
      return;
    final next = {..._data, 'bio': value};
    await vault.write(key, jsonEncode(next));
    _data = next;
    notifyListeners();
  }

  Future<void> setIdleTimeout(int minutes) async {
    if (!appLockIdleChoices.contains(minutes))
      throw const FormatException('Недопустимый таймаут блокировки');
    if (!enabled) {
      _data = {..._data, 'idle': minutes};
      notifyListeners();
      return;
    }
    final next = {..._data, 'idle': minutes};
    await vault.write(key, jsonEncode(next));
    _data = next;
    _touch();
    notifyListeners();
  }

  Future<void> disable(String pin) async {
    if (!await verify(pin)) throw const FormatException('Неверный PIN');
    await vault.delete(key);
    _data = {};
    locked = false;
    notifyListeners();
  }

  void _touch([DateTime? now]) => _lastActivity = now ?? DateTime.now();

  /// Пользователь что-то сделал: сбрасываем отсчёт бездействия.
  void noteActivity() {
    if (!enabled || locked) return;
    _touch();
  }

  /// Возвращает true, если приложение заблокировано по бездействию.
  bool checkIdle([DateTime? now]) {
    if (!enabled || locked) return false;
    final limit = Duration(minutes: idleMinutes);
    if ((now ?? DateTime.now()).difference(_lastActivity) < limit) return false;
    lock();
    return true;
  }

  void lock() {
    if (enabled) {
      locked = true;
      _touch();
      notifyListeners();
    }
  }
}

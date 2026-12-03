import 'dart:convert';
import 'dart:math';
import 'package:cryptography/cryptography.dart';
import 'package:cryptography/helpers.dart';
import 'package:flutter/foundation.dart';
import 'package:local_auth/local_auth.dart';
import 'saved_sessions.dart';

/// A UI lock; OS secure storage continues to protect saved account credentials.
class AppLock extends ChangeNotifier {
  final CredentialVault vault;
  final LocalAuthentication biometrics;
  AppLock(this.vault, {LocalAuthentication? biometrics})
    : biometrics = biometrics ?? LocalAuthentication();
  static const key = 'pingr.app-lock.v1';
  Map<String, dynamic> _data = {};
  bool locked = false, busy = false;
  bool get enabled => _data['hash'] is String;
  bool get biometricEnabled => _data['bio'] == true;
  int get delaySeconds => max(
    0,
    (((_data['until'] as int? ?? 0) - DateTime.now().millisecondsSinceEpoch) /
            1000)
        .ceil(),
  );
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
        'until': !valid && tries >= 5
            ? DateTime.now()
                  .add(Duration(seconds: min(300, 30 * (tries - 4))))
                  .millisecondsSinceEpoch
            : 0,
      };
      await vault.write(key, jsonEncode(next));
      _data = next;
      if (valid) locked = false;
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
      if (ok) locked = false;
      return ok;
    } finally {
      busy = false;
      notifyListeners();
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

  Future<void> disable(String pin) async {
    if (!await verify(pin)) throw const FormatException('Неверный PIN');
    await vault.delete(key);
    _data = {};
    locked = false;
    notifyListeners();
  }

  void lock() {
    if (enabled) {
      locked = true;
      notifyListeners();
    }
  }
}

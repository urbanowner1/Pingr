String normalizedUsername(String value) =>
    value.trim().replaceFirst(RegExp(r'^@'), '').toLowerCase();

String? validateEmail(String? value) {
  if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(value?.trim() ?? '')) {
    return 'Введите email в формате имя@домен';
  }
  return null;
}

String? validateUsername(String? value) {
  final name = normalizedUsername(value ?? '');
  if (!RegExp(r'^[\p{L}\p{Nd}_]{3,24}$', unicode: true).hasMatch(name)) {
    return 'От 3 до 24 букв, цифр или _. Кириллица поддерживается.';
  }
  return null;
}

String? validateDisplayName(String? value) =>
    value == null || value.trim().isEmpty ? 'Укажите имя для профиля' : null;

String? validatePassword(String? value) => value == null || value.length < 8
    ? 'Пароль должен содержать минимум 8 символов'
    : null;

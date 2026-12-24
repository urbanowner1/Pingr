import 'package:flutter/widgets.dart';

/// Supported interface languages. Adding a language here is enough for the
/// settings selector and `AppLocale` persistence to pick it up.
enum AppLanguage {
  ru('RU', 'Русский', Locale('ru')),
  en('EN', 'English', Locale('en'));

  const AppLanguage(this.short, this.nativeName, this.locale);
  final String short;
  final String nativeName;
  final Locale locale;

  static AppLanguage fromCode(String? code) {
    if (code == null) return AppLanguage.ru;
    for (final l in values) {
      if (l.locale.languageCode == code) return l;
    }
    return AppLanguage.ru;
  }
}

/// Every user-visible string lives here. `ru` is the source of truth; any key
/// missing from another dictionary falls back to Russian instead of showing a
/// raw identifier.
class Strings {
  final AppLanguage language;
  final Map<String, String> _values;

  const Strings._(this.language, this._values);

  String _get(String key) => _values[key] ?? _ru[key] ?? key;

  String get(String key) => _get(key);
  String t(String key) => _get(key);

  /// Simple positional interpolation: `t1('poll_votes', {'n': '5'})` replaces
  /// `{n}` inside the template.
  String t1(String key, Map<String, Object?> args) {
    var out = _get(key);
    for (final e in args.entries) {
      out = out.replaceAll('{${e.key}}', '${e.value}');
    }
    return out;
  }

  String get code => language.locale.languageCode;

  static Strings of(Locale locale) =>
      forCode(AppLanguage.fromCode(locale.languageCode));

  static Strings forCode(AppLanguage lang) => Strings._(
    lang,
    lang == AppLanguage.en ? _en : _ru,
  );

  // ── Frequently used getters — keep call sites readable. ────────────────
  String get appName => t('app_name');
  String get settings => t('settings');
  String get languageTitle => t('language');
  String get languageDetail => t('language_detail');
  String get save => t('save');
  String get cancel => t('cancel');
  String get delete => t('delete');
  String get close => t('close');
  String get apply => t('apply');
  String get retry => t('retry');
  String get done => t('done');
  String get search => t('search');
  String get loading => t('loading');
  String get error => t('error');
  String get yes => t('yes');
  String get no => t('no');

  String get pollNoVotes => t('poll_no_votes');
  String get pollVotesOne => t('poll_votes_one');
  String pollVotes(int n) => t1('poll_votes', {'n': n});
}

const _ru = <String, String>{
  'app_name': 'Pingr',
  'settings': 'Настройки',
  'language': 'Язык интерфейса',
  'language_detail': 'Применяется сразу, без перезапуска',
  'save': 'Сохранить',
  'cancel': 'Отмена',
  'delete': 'Удалить',
  'close': 'Закрыть',
  'apply': 'Применить',
  'retry': 'Повторить',
  'done': 'Готово',
  'search': 'Поиск',
  'loading': 'Загрузка…',
  'error': 'Ошибка',
  'yes': 'Да',
  'no': 'Нет',
  // Appearance / preferences
  'prefs_look': 'Оформление',
  'prefs_look_detail': 'Тема, обои, стиль пузырей',
  'prefs_messages': 'Сообщения',
  'prefs_messages_detail': 'Шрифт, размеры, плотность',
  'prefs_list': 'Список чатов',
  'prefs_controls': 'Управление',
  'prefs_access': 'Доступ',
  'theme_mode': 'Режим темы',
  'theme_system': 'Как в системе',
  'theme_light': 'Светлая',
  'theme_dark': 'Тёмная',
  'accent': 'Акцентный цвет',
  'wallpaper': 'Обои',
  'bubble': 'Стиль пузырей',
  'font_size': 'Размер шрифта',
  'message_density': 'Плотность списка',
  'clock_24': '24-часовой формат',
  'show_username': 'Показывать имя пользователя',
  'show_connection': 'Показывать состояние сети',
  'prefs_reset': 'Сбросить настройки',
  'prefs_reset_done': 'Настройки сброшены',
  'group_look': 'Темы и оформление',
  'group_look_detail': 'Цвет, фон и поверхности',
  'group_messages': 'Сообщения',
  'group_messages_detail': 'Пузыри, текст и время',
  'group_list': 'Список чатов',
  'group_list_detail': 'Плотность, аватары и превью',
  'group_controls': 'Управление',
  'group_controls_detail': 'Клавиатура, ввод и вложения',
  'group_access': 'Удобство и доступность',
  'group_access_detail': 'Контраст, движение и подсказки',
  'settings_search_hint': 'Найти настройку',
  'settings_found': 'НАЙДЕНО {n}',
  'settings_reset_section': 'Сбросить раздел',
  'settings_language': 'Язык интерфейса',
  'settings_language_detail': 'Русский или английский без перезапуска',
  'settings_hotkeys': 'Горячие клавиши',
  'settings_device': 'Устройство и связь',
  'settings_device_detail': 'Уведомления, память, PIN, звонки и обновления',
  'settings_sign_out': 'Выйти из аккаунта',
  'settings_copy_name': 'Скопировать имя',
  'settings_name_copied': 'Имя пользователя скопировано',
  'settings_clear_search': 'Очистить поиск',
  'settings_reset_all': 'Сбросить настройки',
  // Cloud presets
  'cloud_section': 'Облачная синхронизация',
  'cloud_section_detail': 'Наборы настроек, доступные на всех устройствах',
  'cloud_save_preset': 'Сохранить текущие настройки в облако',
  'cloud_preset_name': 'Название набора',
  'cloud_preset_hint': 'Например: PC-Home',
  'cloud_presets': 'Наборы в облаке',
  'cloud_empty': 'Пока нет сохранённых наборов',
  'cloud_saved': 'Набор «{name}» сохранён',
  'cloud_applied': 'Набор «{name}» применён',
  'cloud_deleted': 'Набор удалён',
  'cloud_devices': 'Устройства аккаунта',
  'cloud_devices_empty': 'Нет данных об устройствах',
  'cloud_offline': 'Облако недоступно, изменения сохранены локально',
  'cloud_sign_in': 'Войдите, чтобы синхронизировать настройки',
  'cloud_last_seen': 'Был(а) {when}',
  'cloud_this_device': 'это устройство',
  // Polls
  'poll_create': 'Создать опрос',
  'poll_question': 'Вопрос',
  'poll_question_hint': 'О чём спросить?',
  'poll_options': 'Варианты ответа',
  'poll_option_hint': 'Вариант {n}',
  'poll_add_option': 'Добавить вариант',
  'poll_single': 'Один вариант ответа',
  'poll_multiple': 'Несколько ответов',
  'poll_anonymous': 'Анонимный опрос',
  'poll_publish': 'Опубликовать',
  'poll_votes': '{n} голосов',
  'poll_votes_one': '1 голос',
  'poll_no_votes': 'Пока нет голосов',
  'poll_voted': 'Ваш голос учтён',
  'poll_closed': 'Опрос закрыт',
  'poll_close': 'Закрыть опрос',
  'poll_closed_badge': 'Закрыт',
  'poll_need_question': 'Введите вопрос',
  'poll_need_options': 'Нужно минимум два варианта',
  'poll_delete': 'Удалить опрос',
  'poll_retract': 'Отменить голос',
  'poll_from_author': 'Опрос от {name}',
  'poll_error': 'Не удалось обновить опрос',
  // Calls
  'call_incoming': 'Входящий звонок',
  'call_outgoing': 'Вызов…',
  'call_connecting': 'Соединение…',
  'call_active': 'На связи',
  'call_ended': 'Звонок завершён',
  'call_accept': 'Принять',
  'call_decline': 'Отклонить',
  'call_hangup': 'Завершить',
  'call_mute': 'Микрофон',
  'call_speaker': 'Динамик',
  'call_hd': 'HD-звук',
  'call_quality_hint': '48 кГц · Opus · шумоподавление',
  'call_no_mic': 'Нет доступа к микрофону',
  'call_failed': 'Не удалось соединиться',
  // Generic auth/chat
  'sign_out': 'Выйти',
  'profile': 'Профиль',
  'devices': 'Устройства',
  'notifications': 'Уведомления',
  'storage': 'Хранилище',
  'about': 'О приложении',
};

const _en = <String, String>{
  'app_name': 'Pingr',
  'settings': 'Settings',
  'language': 'Interface language',
  'language_detail': 'Applied instantly, no restart needed',
  'save': 'Save',
  'cancel': 'Cancel',
  'delete': 'Delete',
  'close': 'Close',
  'apply': 'Apply',
  'retry': 'Retry',
  'done': 'Done',
  'search': 'Search',
  'loading': 'Loading…',
  'error': 'Error',
  'yes': 'Yes',
  'no': 'No',
  'prefs_look': 'Appearance',
  'prefs_look_detail': 'Theme, wallpaper, bubble style',
  'prefs_messages': 'Messages',
  'prefs_messages_detail': 'Font, sizes, density',
  'prefs_list': 'Chat list',
  'prefs_controls': 'Controls',
  'prefs_access': 'Access',
  'theme_mode': 'Theme mode',
  'theme_system': 'System',
  'theme_light': 'Light',
  'theme_dark': 'Dark',
  'accent': 'Accent color',
  'wallpaper': 'Wallpaper',
  'bubble': 'Bubble style',
  'font_size': 'Font size',
  'message_density': 'List density',
  'clock_24': '24-hour clock',
  'show_username': 'Show username',
  'show_connection': 'Show network status',
  'prefs_reset': 'Reset preferences',
  'prefs_reset_done': 'Preferences reset',
  'group_look': 'Themes & appearance',
  'group_look_detail': 'Color, wallpaper, surfaces',
  'group_messages': 'Messages',
  'group_messages_detail': 'Bubbles, text, time',
  'group_list': 'Chat list',
  'group_list_detail': 'Density, avatars, previews',
  'group_controls': 'Controls',
  'group_controls_detail': 'Keyboard, input, attachments',
  'group_access': 'Accessibility',
  'group_access_detail': 'Contrast, motion, tooltips',
  'settings_search_hint': 'Find a setting',
  'settings_found': 'FOUND {n}',
  'settings_reset_section': 'Reset section',
  'settings_language': 'Interface language',
  'settings_language_detail': 'Russian or English, no restart needed',
  'settings_hotkeys': 'Keyboard shortcuts',
  'settings_device': 'Device & connection',
  'settings_device_detail': 'Notifications, storage, PIN, calls, updates',
  'settings_sign_out': 'Sign out',
  'settings_copy_name': 'Copy username',
  'settings_name_copied': 'Username copied',
  'settings_clear_search': 'Clear search',
  'settings_reset_all': 'Reset preferences',
  'cloud_section': 'Cloud sync',
  'cloud_section_detail': 'Settings presets available on every device',
  'cloud_save_preset': 'Save current settings to cloud',
  'cloud_preset_name': 'Preset name',
  'cloud_preset_hint': 'For example: PC-Home',
  'cloud_presets': 'Cloud presets',
  'cloud_empty': 'No saved presets yet',
  'cloud_saved': 'Preset “{name}” saved',
  'cloud_applied': 'Preset “{name}” applied',
  'cloud_deleted': 'Preset deleted',
  'cloud_devices': 'Account devices',
  'cloud_devices_empty': 'No device data',
  'cloud_offline': 'Cloud unavailable, changes kept locally',
  'cloud_sign_in': 'Sign in to sync your settings',
  'cloud_last_seen': 'Last seen {when}',
  'cloud_this_device': 'this device',
  'poll_create': 'Create poll',
  'poll_question': 'Question',
  'poll_question_hint': 'What do you want to ask?',
  'poll_options': 'Answer options',
  'poll_option_hint': 'Option {n}',
  'poll_add_option': 'Add option',
  'poll_single': 'Single choice',
  'poll_multiple': 'Multiple answers',
  'poll_anonymous': 'Anonymous poll',
  'poll_publish': 'Publish',
  'poll_votes': '{n} votes',
  'poll_votes_one': '1 vote',
  'poll_no_votes': 'No votes yet',
  'poll_voted': 'Your vote is counted',
  'poll_closed': 'Poll closed',
  'poll_close': 'Close poll',
  'poll_closed_badge': 'Closed',
  'poll_need_question': 'Enter a question',
  'poll_need_options': 'At least two options required',
  'poll_delete': 'Delete poll',
  'poll_retract': 'Retract vote',
  'poll_from_author': 'Poll by {name}',
  'poll_error': 'Could not update the poll',
  'call_incoming': 'Incoming call',
  'call_outgoing': 'Calling…',
  'call_connecting': 'Connecting…',
  'call_active': 'Connected',
  'call_ended': 'Call ended',
  'call_accept': 'Accept',
  'call_decline': 'Decline',
  'call_hangup': 'Hang up',
  'call_mute': 'Microphone',
  'call_speaker': 'Speaker',
  'call_hd': 'HD audio',
  'call_quality_hint': '48 kHz · Opus · noise suppression',
  'call_no_mic': 'Microphone unavailable',
  'call_failed': 'Could not connect',
  'sign_out': 'Sign out',
  'profile': 'Profile',
  'devices': 'Devices',
  'notifications': 'Notifications',
  'storage': 'Storage',
  'about': 'About',
};

/// Inherited widget that publishes the active [Strings] to the whole tree.
/// Reading it through `AppLocale.of(context)` makes every dependent widget
/// rebuild on language change — this is what gives instant reactivity.
class AppLocale extends InheritedNotifier<ValueNotifier<AppLanguage>> {
  const AppLocale({
    super.key,
    required ValueNotifier<AppLanguage> controller,
    required super.child,
  }) : super(notifier: controller);

  /// Convenience: build a [Strings] bundle for the current language.
  static Strings strings(BuildContext context) {
    final c = context.dependOnInheritedWidgetOfExactType<AppLocale>();
    return Strings.forCode(c?.notifier?.value ?? AppLanguage.ru);
  }

  static AppLanguage languageOf(BuildContext context) {
    final c = context.dependOnInheritedWidgetOfExactType<AppLocale>();
    return c?.notifier?.value ?? AppLanguage.ru;
  }

  static Locale localeOf(BuildContext context) =>
      languageOf(context).locale;
}

/// Extension so screens can write `context.s('poll_create')` with no import of
/// [Strings] itself. Uses [AppLocale] so the rebuild dependency is registered.
extension StringsContext on BuildContext {
  Strings get s => AppLocale.strings(this);
  AppLanguage get language => AppLocale.languageOf(this);
}

import 'package:flutter/cupertino.dart';

import '../data/i18n.dart';

enum PreferenceGroup { look, messages, list, controls, access }

enum PreferenceKind { toggle, choice, slider }

class PreferenceOption {
  final Object value;
  final String label;
  final Color? color;
  const PreferenceOption(this.value, this.label, [this.color]);
}

class PreferenceSpec {
  final String key, title, detail;
  final PreferenceGroup group;
  final PreferenceKind kind;
  final IconData icon;
  final List<PreferenceOption> options;
  final double min, max;
  final bool percent;
  const PreferenceSpec(
    this.key,
    this.title,
    this.detail,
    this.group,
    this.icon, {
    this.kind = PreferenceKind.toggle,
    this.options = const [],
    this.min = 0,
    this.max = 1,
    this.percent = false,
  });
}

Map<PreferenceGroup, String> groupNames(Strings s) => {
  PreferenceGroup.look: s.t('group_look'),
  PreferenceGroup.messages: s.t('group_messages'),
  PreferenceGroup.list: s.t('group_list'),
  PreferenceGroup.controls: s.t('group_controls'),
  PreferenceGroup.access: s.t('group_access'),
};
Map<PreferenceGroup, String> groupDetails(Strings s) => {
  PreferenceGroup.look: s.t('group_look_detail'),
  PreferenceGroup.messages: s.t('group_messages_detail'),
  PreferenceGroup.list: s.t('group_list_detail'),
  PreferenceGroup.controls: s.t('group_controls_detail'),
  PreferenceGroup.access: s.t('group_access_detail'),
};
const groupIcons = {
  PreferenceGroup.look: CupertinoIcons.paintbrush,
  PreferenceGroup.messages: CupertinoIcons.chat_bubble_2,
  PreferenceGroup.list: CupertinoIcons.rectangle_grid_1x2,
  PreferenceGroup.controls: CupertinoIcons.keyboard,
  PreferenceGroup.access: CupertinoIcons.eye,
};
const preferenceSpecs = <PreferenceSpec>[
  PreferenceSpec(
    'mode',
    'Режим темы',
    'Автоматически или по вашему выбору',
    PreferenceGroup.look,
    CupertinoIcons.moon,
    kind: PreferenceKind.choice,
    options: [
      PreferenceOption('system', 'Системная'),
      PreferenceOption('light', 'Светлая'),
      PreferenceOption('dark', 'Тёмная'),
      PreferenceOption('black', 'AMOLED'),
    ],
  ),
  PreferenceSpec(
    'palette',
    'Акцентный цвет',
    'Восемь палитр, включая цвет устройства',
    PreferenceGroup.look,
    CupertinoIcons.color_filter,
    kind: PreferenceKind.choice,
    options: [
      PreferenceOption('sapphire', 'Sapphire', Color(0xFF1A73E8)),
      PreferenceOption('emerald', 'Изумруд', Color(0xFF087F68)),
      PreferenceOption('rose', 'Роза', Color(0xFFC54470)),
      PreferenceOption('amber', 'Янтарь', Color(0xFFB56814)),
      PreferenceOption('lilac', 'Лаванда', Color(0xFF7960C9)),
      PreferenceOption('dynamic', 'Material You', Color(0xFF57A18B)),
      PreferenceOption('neon', 'Неон', Color(0xFFAD37E8)),
      PreferenceOption('mono', 'Монохром', Color(0xFF777777)),
    ],
  ),
  PreferenceSpec(
    'wallpaper',
    'Фон диалогов',
    'Спокойный фон или лёгкий узор',
    PreferenceGroup.look,
    CupertinoIcons.photo,
    kind: PreferenceKind.choice,
    options: [
      PreferenceOption('plain', 'Чистый'),
      PreferenceOption('glow', 'Сияние'),
      PreferenceOption('dots', 'Точки'),
      PreferenceOption('grid', 'Сетка'),
    ],
  ),
  PreferenceSpec(
    'language',
    'Язык интерфейса',
    'Русский или английский без перезапуска',
    PreferenceGroup.look,
    CupertinoIcons.globe,
    kind: PreferenceKind.choice,
    options: [
      PreferenceOption('ru', 'Русский'),
      PreferenceOption('en', 'English'),
    ],
  ),
  PreferenceSpec(
    'card',
    'Скругление карточек',
    'Радиус поверхностей интерфейса',
    PreferenceGroup.look,
    CupertinoIcons.square,
    kind: PreferenceKind.slider,
    min: 4,
    max: 28,
  ),
  PreferenceSpec(
    'shadows',
    'Мягкие тени',
    'Небольшая глубина карточек и сообщений',
    PreferenceGroup.look,
    CupertinoIcons.square_stack_3d_up,
  ),
  PreferenceSpec(
    'font',
    'Размер текста сообщений',
    'Шрифт переписки от 12 до 26',
    PreferenceGroup.messages,
    CupertinoIcons.textformat_size,
    kind: PreferenceKind.slider,
    min: 12,
    max: 26,
  ),
  PreferenceSpec(
    'bubble',
    'Скругление пузырей',
    'Форма входящих и исходящих сообщений',
    PreferenceGroup.messages,
    CupertinoIcons.bubble_left,
    kind: PreferenceKind.slider,
    min: 4,
    max: 28,
  ),
  PreferenceSpec(
    'bubbleStyle',
    'Стиль сообщений',
    'Насыщенные или тональные пузыри',
    PreferenceGroup.messages,
    CupertinoIcons.chat_bubble,
    kind: PreferenceKind.choice,
    options: [
      PreferenceOption('solid', 'Насыщенный'),
      PreferenceOption('soft', 'Мягкий'),
    ],
  ),
  PreferenceSpec(
    'gradient',
    'Градиент исходящих',
    'Плавный переход акцентного цвета',
    PreferenceGroup.messages,
    CupertinoIcons.wand_stars,
  ),
  PreferenceSpec(
    'messagePadding',
    'Отступ внутри пузыря',
    'Больше воздуха вокруг текста',
    PreferenceGroup.messages,
    CupertinoIcons.arrow_up_left_arrow_down_right,
    kind: PreferenceKind.slider,
    min: 8,
    max: 20,
  ),
  PreferenceSpec(
    'messageGap',
    'Расстояние между сообщениями',
    'Вертикальный интервал переписки',
    PreferenceGroup.messages,
    CupertinoIcons.arrow_up_arrow_down,
    kind: PreferenceKind.slider,
    min: 2,
    max: 20,
  ),
  PreferenceSpec(
    'bubbleWidth',
    'Ширина сообщений',
    'Доля доступного пространства диалога',
    PreferenceGroup.messages,
    CupertinoIcons.arrow_left_right,
    kind: PreferenceKind.slider,
    min: .55,
    max: .9,
    percent: true,
  ),
  PreferenceSpec(
    'boldMessages',
    'Плотный текст',
    'Полужирное начертание сообщений',
    PreferenceGroup.messages,
    CupertinoIcons.bold,
  ),
  PreferenceSpec(
    'showTime',
    'Время сообщений',
    'Показывать время внутри пузыря',
    PreferenceGroup.messages,
    CupertinoIcons.clock,
  ),
  PreferenceSpec(
    'showRead',
    'Статусы прочтения',
    'Показывать отметки отправки и прочтения',
    PreferenceGroup.messages,
    CupertinoIcons.check_mark_circled,
  ),
  PreferenceSpec(
    'showDates',
    'Разделители дат',
    'Подписи дней в истории переписки',
    PreferenceGroup.messages,
    CupertinoIcons.calendar,
  ),
  PreferenceSpec(
    'clock24',
    '24-часовое время',
    'Иначе используется формат AM/PM',
    PreferenceGroup.messages,
    CupertinoIcons.time,
  ),
  PreferenceSpec(
    'density',
    'Плотность списка',
    'Компактно, обычно или свободно',
    PreferenceGroup.list,
    CupertinoIcons.list_bullet,
    kind: PreferenceKind.choice,
    options: [
      PreferenceOption('compact', 'Компактно'),
      PreferenceOption('comfortable', 'Обычно'),
      PreferenceOption('spacious', 'Свободно'),
    ],
  ),
  PreferenceSpec(
    'avatarSize',
    'Размер аватаров',
    'Аватары в списке переписок',
    PreferenceGroup.list,
    CupertinoIcons.person_crop_circle,
    kind: PreferenceKind.slider,
    min: 32,
    max: 60,
  ),
  PreferenceSpec(
    'showAvatars',
    'Аватары чатов',
    'Показывать изображения рядом с названиями',
    PreferenceGroup.list,
    CupertinoIcons.person_2,
  ),
  PreferenceSpec(
    'showPreview',
    'Превью сообщений',
    'Последнее сообщение в списке чатов',
    PreferenceGroup.list,
    CupertinoIcons.text_alignleft,
  ),
  PreferenceSpec(
    'previewLines',
    'Строки превью',
    'Одна или две строки последнего сообщения',
    PreferenceGroup.list,
    CupertinoIcons.text_justify,
    kind: PreferenceKind.choice,
    options: [PreferenceOption(1, 'Одна'), PreferenceOption(2, 'Две')],
  ),
  PreferenceSpec(
    'showBadges',
    'Счётчики непрочитанных',
    'Число новых сообщений рядом с чатом',
    PreferenceGroup.list,
    CupertinoIcons.number_circle,
  ),
  PreferenceSpec(
    'showPresence',
    'Индикаторы онлайна',
    'Отображать, когда собеседник в сети',
    PreferenceGroup.list,
    CupertinoIcons.circle,
  ),
  PreferenceSpec(
    'showTyping',
    'Индикатор печати',
    'Отображать статус «Печатает…»',
    PreferenceGroup.list,
    CupertinoIcons.ellipsis,
  ),
  PreferenceSpec(
    'sidebarWidth',
    'Ширина панели чатов',
    'Применяется к двухпанельному окну Windows',
    PreferenceGroup.list,
    CupertinoIcons.sidebar_left,
    kind: PreferenceKind.slider,
    min: 280,
    max: 420,
  ),
  PreferenceSpec(
    'showConnection',
    'Состояние подключения',
    'Статус соединения под списком чатов',
    PreferenceGroup.list,
    CupertinoIcons.wifi,
  ),
  PreferenceSpec(
    'sendOnEnter',
    'Отправлять по Enter',
    'Shift+Enter добавляет строку. Ctrl+Enter работает всегда.',
    PreferenceGroup.controls,
    CupertinoIcons.return_icon,
  ),
  PreferenceSpec(
    'spellCheck',
    'Подсказки клавиатуры',
    'Автокоррекция и предложения при вводе',
    PreferenceGroup.controls,
    CupertinoIcons.textformat_abc,
  ),
  PreferenceSpec(
    'confirmFiles',
    'Подтверждать открытие файлов',
    'Спрашивать перед открытием вложения',
    PreferenceGroup.controls,
    CupertinoIcons.doc,
  ),
  PreferenceSpec(
    'keepDrafts',
    'Черновики во время сеанса',
    'Хранить набранный текст до выхода из аккаунта',
    PreferenceGroup.controls,
    CupertinoIcons.pencil,
  ),
  PreferenceSpec(
    'emojiButton',
    'Кнопка эмодзи',
    'Показывать выбор эмодзи в поле ввода',
    PreferenceGroup.controls,
    CupertinoIcons.smiley,
  ),
  PreferenceSpec(
    'haptics',
    'Виброотклик Android',
    'Лёгкий отклик при отправке сообщения',
    PreferenceGroup.controls,
    CupertinoIcons.device_phone_portrait,
  ),
  PreferenceSpec(
    'animations',
    'Анимации переходов',
    'Плавное открытие экранов',
    PreferenceGroup.access,
    CupertinoIcons.play_circle,
  ),
  PreferenceSpec(
    'contrast',
    'Повышенный контраст',
    'Более заметные подписи и границы',
    PreferenceGroup.access,
    CupertinoIcons.circle_lefthalf_fill,
  ),
  PreferenceSpec(
    'tooltips',
    'Подсказки кнопок',
    'Названия действий при наведении и удержании',
    PreferenceGroup.access,
    CupertinoIcons.question_circle,
  ),
  PreferenceSpec(
    'showUsername',
    'Имя пользователя в диалоге',
    'Показывать @имя под заголовком чата',
    PreferenceGroup.access,
    CupertinoIcons.at,
  ),
];

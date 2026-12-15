// Настройки и темы — значения по умолчанию те же, что в веб-версии (src/core/settings.js).
// Хранятся одним JSON в SharedPreferences; меняются через Riverpod — перерисовывается только то, что зависит.
import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/cupertino.dart' show CupertinoColors, CupertinoDynamicColor;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../features/shell/colors.dart' show paletteWith;

class Palette {
  const Palette(this.label, {required this.bg, required this.text, required this.muted, required this.accent, required this.panel, required this.onAccent, required this.bar, required this.barText, required this.line, required this.hl, required this.verseNum, this.dark = false});
  final String label;
  final Color bg, text, muted, accent, panel, onAccent, bar, barText, line, hl, verseNum;
  final bool dark;

  // Сравнение по значению: paletteWith() каждый раз собирает новый объект, а без == подписки
  // `select((s) => s.palette)` перестраивали бы экран при любой смене любой настройки
  @override
  bool operator ==(Object other) =>
      other is Palette &&
      other.label == label &&
      other.dark == dark &&
      other.bg == bg &&
      other.text == text &&
      other.muted == muted &&
      other.accent == accent &&
      other.panel == panel &&
      other.onAccent == onAccent &&
      other.bar == bar &&
      other.barText == barText &&
      other.line == line &&
      other.hl == hl &&
      other.verseNum == verseNum;

  @override
  int get hashCode => Object.hash(label, dark, bg, text, muted, accent, panel, onAccent, bar, barText, line, hl, verseNum);

  // Нижнее меню — отдельным цветом, чтобы не сливалось ни с текстом, ни с открытым окном (--tabbar веб-версии).
  // Тёплая, мята, лаванда, закат, контраст — как верхняя панель темы (и её свой цвет, если задан)
  static const _tabbar = {'Светлая': 0xf2f2f4, 'Сепия': 0xffffff, 'Тёмная': 0x2c2c2f, 'Океан': 0x1f3150, 'Чёрная': 0x1c1c1e};
  Color get tabbar => _tabbar[label] != null ? _c(_tabbar[label]!) : bar;
  Color get tabbarText => _tabbar.containsKey(label) ? text : barText;
}

Color _c(int v) => Color(0xFF000000 | v);

final themes = <String, Palette>{
  'light': Palette('Светлая', bg: _c(0xffffff), text: _c(0x121212), muted: _c(0x5f5f5f), accent: _c(0x1c1c1e), panel: _c(0xffffff), onAccent: _c(0xffffff), bar: _c(0xffffff), barText: _c(0x121212), line: _c(0xe7e7e7), hl: _c(0xfbe7a1), verseNum: _c(0x6e6e6e)),
  'warm': Palette('Тёплая', bg: _c(0xf6f5f2), text: _c(0x1d1c1a), muted: _c(0x68655e), accent: _c(0x8c5e28), panel: _c(0xffffff), onAccent: _c(0xffffff), bar: _c(0x38363a), barText: _c(0xf3f1ec), line: _c(0xe3e0d9), hl: _c(0xf6e3a8), verseNum: _c(0x55524c)),
  'sepia': Palette('Сепия', bg: _c(0xf3e9d7), text: _c(0x3b2f22), muted: _c(0x6e604c), accent: _c(0x8b5a24), panel: _c(0xfaf3e6), onAccent: _c(0xffffff), bar: _c(0x4a3d2f), barText: _c(0xf6ecda), line: _c(0xe2d4bb), hl: _c(0xebd189), verseNum: _c(0x6b5a44)),
  'mint': Palette('Мята', bg: _c(0xf2faf6), text: _c(0x14261f), muted: _c(0x4b665b), accent: _c(0x1b7a5c), panel: _c(0xffffff), onAccent: _c(0xffffff), bar: _c(0xe2f2ea), barText: _c(0x14261f), line: _c(0xd3e8dc), hl: _c(0xf5e3a0), verseNum: _c(0x4b665b)),
  'lavender': Palette('Лаванда', bg: _c(0xf6f3fc), text: _c(0x221a33), muted: _c(0x5b5373), accent: _c(0x6346c2), panel: _c(0xffffff), onAccent: _c(0xffffff), bar: _c(0xebe4f8), barText: _c(0x221a33), line: _c(0xe2daf2), hl: _c(0xf3e3a6), verseNum: _c(0x5b5373)),
  'sunset': Palette('Закат', bg: _c(0xfff6f0), text: _c(0x2a1a12), muted: _c(0x6b5243), accent: _c(0xb4451f), panel: _c(0xffffff), onAccent: _c(0xffffff), bar: _c(0xffe5d4), barText: _c(0x2a1a12), line: _c(0xf1dccd), hl: _c(0xfde2a0), verseNum: _c(0x6b5243)),
  'contrast': Palette('Контраст', bg: _c(0xffffff), text: _c(0x000000), muted: _c(0x303030), accent: _c(0x0037b3), panel: _c(0xffffff), onAccent: _c(0xffffff), bar: _c(0x000000), barText: _c(0xffffff), line: _c(0x5c5c5c), hl: _c(0xffe14d), verseNum: _c(0x000000)),
  'dark': Palette('Тёмная', dark: true, bg: _c(0x161617), text: _c(0xdedbd4), muted: _c(0x8d8a84), accent: _c(0xd9a35c), panel: _c(0x212123), onAccent: _c(0x161617), bar: _c(0x0c0c0d), barText: _c(0xe8e5de), line: _c(0x2e2e31), hl: _c(0x5b4a1c), verseNum: _c(0xa7a39b)),
  'ocean': Palette('Океан', dark: true, bg: _c(0x0f1a2a), text: _c(0xdfe7f1), muted: _c(0x93a3b8), accent: _c(0x5cb8f0), panel: _c(0x16243a), onAccent: _c(0x0f1a2a), bar: _c(0x0a1422), barText: _c(0xe6eef8), line: _c(0x24344d), hl: _c(0x1f4a6b), verseNum: _c(0x8ea2bb)),
  'black': Palette('Чёрная', dark: true, bg: _c(0x000000), text: _c(0xe4e4e4), muted: _c(0x9a9a9a), accent: _c(0xe8b86a), panel: _c(0x0f0f10), onAccent: _c(0x000000), bar: _c(0x000000), barText: _c(0xf0f0f0), line: _c(0x28282a), hl: _c(0x4a3b12), verseNum: _c(0x8f8f8f)),
};

class Settings {
  const Settings(this.j);
  final Map<String, dynamic> j;

  static const defaults = <String, dynamic>{
    'theme': 'light',
    'fontSize': 19.0,
    'lineHeight': 1.45,
    'verseSpacing': 0.55,
    'showVerseNumbers': true,
    'showStrongs': false,
    // подстрочник: какие строки слова показывать (вторая панель под шапкой)
    'ilBar': true, // панель подстрочника раскрыта
    'ilGloss': true,
    'ilOrig': true,
    'ilStrong': true,
    'showHeadings': true,
    'chapterTitleSize': 2.1,
    'verseNumSize': 0.6,
    'headingSize': 0.8,
    'syncScroll': true,
    'splitLayout': 'auto',
    'splitRatio': 0.5,
    'primaryModule': 'rst-plus',
    'audioFollowsTranslation': true, // сменили перевод во время чтения вслух — запись на его языке
    // Оформление и меню (функция «Оболочка», lib/features/shell) — ключи и значения как в веб-версии
    'fontFamily': 'system',
    'fontWeight': 400,
    'textWidth': 44.0, // em, на широком экране
    'textAlign': 'left', // left | justify
    'strongSize': 0.5, // em
    'strongPos': 'sup', // sup | inline | sub
    'verseNumPos': 'sup', // sup | inline
    'uiFontSize': 15.0, // px — меню, окна, кнопки
    'barHeight': 46.0, // px — верхняя панель: капсула 36 и по 5 сверху и снизу (как у панели подстрочника)
    'animations': true,
    'iosStyle': false, // «Стиль iPhone» (ios_style.dart)
    'textMargin': -1.0, // поля текста по бокам, px; -1 — как принято (20 в стиле iPhone, иначе 16)
    'focusMode': false,
    'bookMode': false,
    'readingStyle': 'scroll', // scroll — лентой; pages — страницами, листаются вбок (как в Swift-версии)
    'continuousVerses': false,
    'showXrefButtons': true,
    'showIllustrations': true,
    'colorOverrides': <String, dynamic>{}, // свои цвета поверх темы: { accent: '#…', bar: '#…', strong: '#…' }
    'commentaryFontSize': 19.0,
    'commentView': 'below', // комментарии в тексте: below — текстом под стихом, tag — меткой после стиха
    'menu': <String, dynamic>{'help': true, 'lastBookmark': true, 'sermons': true, 'plans': true, 'listen': true, 'maps': true, 'manuscripts': true, 'focus': false, 'book': false, 'split': true},
  };

  T get<T>(String k) {
    // стиль iPhone: «Уменьшение движения» в системе выключает анимации и здесь
    if (k == 'animations' && systemReduceMotion.value && (_iosDefault || j['iosStyle'] == true)) return false as T;
    if (k == 'iosStyle' && _iosDefault) return true as T; // на iPhone — всегда
    return (j[k] ?? (k == 'iosStyle' ? _iosDefault : defaults[k])) as T;
  }
  // стиль iPhone по умолчанию — на iPhone и iPad (выключить — в «Оформлении»)
  static final bool _iosDefault = !kIsWeb && Platform.isIOS;
  double d(String k) => ((j[k] ?? defaults[k]) as num).toDouble();
  /// Тема со своими цветами поверх (настройка colorOverrides) — для читалки, окон и MaterialApp
  Palette get palette => paletteWith(basePalette, (j['colorOverrides'] as Map?)?.cast<String, dynamic>() ?? const {});
  Palette get basePalette {
    final id = resolveTheme(get<String>('theme'), systemDark.value);
    // стиль iPhone: «Системная», «Светлая» и «Тёмная» — в системных цветах iOS; остальные темы — свои цвета
    if (get<bool>('iosStyle') && (id == 'light' || id == 'dark')) return id == 'dark' ? iosDark : iosLight;
    return themes[id] ?? themes['light']!;
  }
  Settings copyWith(Map<String, dynamic> patch) => Settings({...j, ...patch});
}

/// Системные цвета iOS (стиль iPhone): фон, label, secondaryLabel, systemBlue, фон групп, разделитель
// Цвета — системные цвета UIKit (CupertinoColors) для светлой / тёмной темы iPhone и для «Повышения контраста»
// (Универсальный доступ → Дисплей и размер текста); ничего своего: systemBackground, label, secondaryLabel,
// systemBlue, systemGroupedBackground (приподнятый — для окон), separator
Color sysColor(CupertinoDynamicColor c, {required bool dark, bool elevated = false}) {
  final hc = systemContrast.value;
  if (dark) return elevated ? (hc ? c.darkHighContrastElevatedColor : c.darkElevatedColor) : (hc ? c.darkHighContrastColor : c.darkColor);
  return elevated ? (hc ? c.highContrastElevatedColor : c.elevatedColor) : (hc ? c.highContrastColor : c.color);
}

Palette _iosPalette(bool dark) => Palette(dark ? 'iOS тёмная' : 'iOS',
    dark: dark,
    bg: sysColor(CupertinoColors.systemBackground, dark: dark),
    text: sysColor(CupertinoColors.label, dark: dark),
    muted: sysColor(CupertinoColors.secondaryLabel, dark: dark),
    accent: sysColor(CupertinoColors.systemBlue, dark: dark),
    panel: sysColor(CupertinoColors.systemGroupedBackground, dark: dark, elevated: true),
    onAccent: const Color(0xffffffff),
    bar: sysColor(CupertinoColors.systemBackground, dark: dark),
    barText: sysColor(CupertinoColors.label, dark: dark),
    line: sysColor(CupertinoColors.separator, dark: dark),
    hl: dark ? _c(0x5b4a1c) : _c(0xffe79a), // выделение стиха — своё (у UIKit такого цвета нет)
    verseNum: sysColor(CupertinoColors.secondaryLabel, dark: dark));
Palette get iosLight => _iosPalette(false);
Palette get iosDark => _iosPalette(true);

/// «Повышение контраста» на iPhone (ставит главное окно из настроек системы)
final systemContrast = ValueNotifier<bool>(false);

/// «Уменьшение движения» на iPhone: в стиле iPhone анимации приложения выключаются
final systemReduceMotion = ValueNotifier<bool>(false);

late SharedPreferences prefs;

/// Тема системы тёмная (ставит главное окно из MediaQuery/платформы) — для темы «Как в системе»
final systemDark = ValueNotifier<bool>(false);

/// Цвета строки состояния и нижней системной панели Android по теме (syncSystemBars в веб-версии):
/// сверху — как верхняя панель, снизу — как окна; значки светлые на тёмном и тёмные на светлом
SystemUiOverlayStyle systemBarsStyle(Palette p) {
  Brightness on(Color c) => ThemeData.estimateBrightnessForColor(c) == Brightness.dark ? Brightness.light : Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: p.bar,
    statusBarIconBrightness: on(p.bar),
    statusBarBrightness: ThemeData.estimateBrightnessForColor(p.bar), // iOS: наоборот
    systemNavigationBarColor: p.panel,
    systemNavigationBarIconBrightness: on(p.panel),
    systemNavigationBarDividerColor: p.panel,
    systemNavigationBarContrastEnforced: false,
  );
}

/// Тема «Как в системе» (theme: auto) — светлая или тёмная по системе; неизвестная — светлая (resolveTheme в веб-версии)
String resolveTheme(String theme, bool prefersDark) {
  if (theme == 'auto') return prefersDark ? 'dark' : 'light';
  return themes.containsKey(theme) ? theme : 'light';
}

/// Настройки из старых версий (migrateSettings в веб-версии): v2 — «Как в системе» была светлой;
/// v3 — «свои цвета» стали отдельными для каждого цвета, прежние (colors при customColors) переносим как есть.
/// Метка v есть не у всех (в Flutter её раньше не было): без неё v2 не трогаем — только переносим старые цвета.
Map<String, dynamic> migrateSettings(Map<String, dynamic> s) {
  var out = s;
  final v = (s['v'] as num?)?.toInt();
  if (v != null && v < 2) out = {...out, 'theme': (out['theme'] == null || out['theme'] == 'auto') ? 'light' : out['theme']};
  if (v == null || v < 3) {
    final has = out.containsKey('customColors') || out.containsKey('colors');
    if (has) {
      final colors = out['colors'];
      out = {...out}
        ..['colorOverrides'] = out['customColors'] == true && colors is Map ? colors.cast<String, dynamic>() : (out['colorOverrides'] is Map ? out['colorOverrides'] : <String, dynamic>{})
        ..['customColors'] = false
        ..remove('colors');
    }
    out = {...out, 'v': 3};
  }
  return out;
}

class SettingsNotifier extends Notifier<Settings> {
  @override
  Settings build() {
    final raw = prefs.getString('settings');
    // Тема системы сменилась — «Как в системе» перекрашивает всё (палитра считается заново)
    void onSystem() => state = Settings(state.j);
    systemDark.addListener(onSystem);
    ref.onDispose(() => systemDark.removeListener(onSystem));
    systemContrast.addListener(onSystem);
    systemReduceMotion.addListener(onSystem);
    ref.onDispose(() {
      systemContrast.removeListener(onSystem);
      systemReduceMotion.removeListener(onSystem);
    });
    var j = <String, dynamic>{};
    try {
      if (raw != null) j = migrateSettings((jsonDecode(raw) as Map).cast<String, dynamic>());
    } catch (_) {
      // повреждённые настройки — значения по умолчанию
    }
    return Settings(j);
  }

  void set(Map<String, dynamic> patch) {
    state = state.copyWith(patch);
    prefs.setString('settings', jsonEncode(state.j));
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, Settings>(SettingsNotifier.new);

// Значок приложения на выбор (Android): новый (основной), прежний и варианты без цвета и без градиента.
// Нативная часть — канал kolos/icon в KolosActivity.kt: у каждого значка свой ярлык (activity-alias), включён один.
// Картинки для выбора — assets/brand/icons (их делает tool/icons/gen_icons.py вместе с самими значками).
import 'dart:io';

import 'package:flutter/services.dart';

/// Ключ значка → название в настройках (ключи — как в KolosActivity.ICONS и gen_icons.py)
const appIcons = <(String, String)>[
  ('default', 'Новый'),
  ('classic', 'Прежний'),
  ('graphite', 'Графит'),
  ('blue', 'Синий'),
  ('graphite_solid', 'Графит без градиента'),
  ('light', 'Светлый'),
  ('light_graphite', 'Светлый графит'),
];

const _channel = MethodChannel('kolos/icon');

bool get appIconSupported => Platform.isAndroid;

String appIconAsset(String key) => 'assets/brand/icons/$key.png';

Future<String> currentAppIcon() async {
  if (!appIconSupported) return 'default';
  try {
    return await _channel.invokeMethod<String>('get') ?? 'default';
  } catch (_) {
    return 'default';
  }
}

/// Значок сменится, когда человек выйдет из приложения (иначе Android может закрыть его на ходу)
Future<void> setAppIcon(String key) async {
  if (!appIconSupported) return;
  try {
    await _channel.invokeMethod<void>('set', key);
  } catch (_) {}
}

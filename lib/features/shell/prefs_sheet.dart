// Настройки (PrefsSheet.jsx): короткий список крупных строк, каждая открывает своё окно или страницу:
// язык, инструкция, оформление, меню «Ещё», аудио, библиотека модулей, мои данные, что нового, обновления, о приложении.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:in_app_update/in_app_update.dart';

import '../../core/i18n.dart';
import '../../core/settings.dart';
import '../../ui/ios_style.dart';
import '../../ui/kit.dart';
import '../hub.dart';
import 'about_sheet.dart';
import 'app_icon.dart';
import '../bookmarks/sel_actions.dart' show SelActionsEditor;
import 'appearance_sheet.dart';
import 'colors.dart';
import 'flags.dart';
import 'fonts.dart';
import 'help_sheet.dart';
import 'intl_data.dart';
import 'library_sheet.dart';
import 'news_sheet.dart';
import 'plural.dart';
import 'sheet.dart';

/// Куда другие функции добавляют свои блоки на страницу «Аудио» (например, «Книги без интернета» —
/// функция аудио): `audioSettingsExtras.add((context, ref) => …)` в своей register().
final List<Widget Function(BuildContext context, WidgetRef ref)> audioSettingsExtras = [];

Future<void> openPrefs(BuildContext context, {String? page}) => showAppSheet(context, (_) => PrefsSheet(opener: context, page: page));


/// Круглый флажок (Flag.jsx, .flag): рисунок из flags.dart, обрезка кругом, тонкая обводка (как в веб-версии).
class Flag extends ConsumerWidget {
  const Flag(this.code, {super.key, this.size = 30});
  final String code;
  final double size;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dark = paletteOf(ref).dark;
    final svg = flagSvg(code);
    return Container(
      width: size,
      height: size,
      clipBehavior: Clip.antiAlias,
      decoration: const BoxDecoration(shape: BoxShape.circle),
      foregroundDecoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: dark ? const Color(0x38FFFFFF) : const Color(0x2E000000))),
      child: svg == null ? null : SvgPicture.string(svg, width: size, height: size),
    );
  }
}

// Что показывать в меню «Ещё» (остальное — в «Настройках»)
final _menuItems = <(String, String, String?)>[
  ('help', 'Инструкция', null),
  ('lastBookmark', '«К последней закладке»', null),
  ('sermons', 'Проповеди', null),
  ('plans', 'Планы чтения', null),
  ('listen', '«Слушать с этого места»', null),
  ('maps', 'Карты', null),
  ('focus', 'Чтение без кнопок', 'Без кнопок в тексте, панель прячется при прокрутке'),
  ('book', '«Как книга»', null),
  ('split', 'Синхронная прокрутка и расположение панелей', 'Только при разделённом экране'),
  ('parallel', 'Читать параллельно', 'Включает и выключает вторую панель'),
  for (final q in quickToggles) ('q_${q.$1}', q.$2, null),
];

/// Сменить язык интерфейса сразу, без перезапуска: словарь, названия книг, формы чисел — и перерисовка приложения
Future<void> changeLanguage(WidgetRef ref, String code) async {
  await setLang(code);
  await loadPlurals();
  // Приложение перерисовывается по настройкам: служебная отметка заставляет перестроить всё, что от них зависит
  ref.read(settingsProvider.notifier).set({'langTick': DateTime.now().millisecondsSinceEpoch});
}

class PrefsSheet extends ConsumerStatefulWidget {
  const PrefsSheet({super.key, required this.opener, this.page});
  final BuildContext opener;
  /// Сразу открыть раздел (например, «menu» — что показывать в «Ещё»)
  final String? page;
  @override
  ConsumerState<PrefsSheet> createState() => _PrefsSheetState();
}

class _PrefsSheetState extends ConsumerState<PrefsSheet> {
  late String? _page = widget.page;
  bool _checking = false;
  bool _available = false;
  String _icon = 'default'; // выбранный значок приложения (Android)

  @override
  void initState() {
    super.initState();
    currentAppIcon().then((k) {
      if (mounted) setState(() => _icon = k);
    });
    if (Platform.isAndroid) {
      // Тихая проверка: если Google Play знает о новой версии, строка покажет «новая»
      InAppUpdate.checkForUpdate().then((i) {
        if (mounted) setState(() => _available = i.updateAvailability == UpdateAvailability.updateAvailable);
      }, onError: (_) {});
    }
  }

  Future<void> _check() async {
    setState(() => _checking = true);
    try {
      final i = await InAppUpdate.checkForUpdate();
      final avail = i.updateAvailability == UpdateAvailability.updateAvailable;
      if (mounted) setState(() => _available = avail);
      if (avail) {
        await InAppUpdate.performImmediateUpdate();
      } else if (mounted) {
        toast(context, t('У вас последняя версия'));
      }
    } catch (e) {
      if (mounted) toast(context, t('Не удалось проверить: {error}', {'error': '$e'.replaceAll('PlatformException', '').trim()}));
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(settingsProvider);
    final pal = effectivePalette(s);
    final lang = langs.firstWhere((l) => l.code == currentLang, orElse: () => langs.first);
    // на широком экране это меню ⋮ в шапке, на телефоне — лист «Ещё» (usePhoneLayout в веб-версии)
    final wide = MediaQuery.sizeOf(context).width >= 900;
    final title = switch (_page) { 'lang' => t('Язык'), 'menu' => wide ? t('Меню ⋮') : t('Меню «Ещё»'), 'audio' => t('Аудио'), 'icon' => t('Значок приложения'), 'selbar' => t('Кнопки выделения'), _ => t('Настройки') };
    final myData = Hub.moreItems.where((m) => m.id == 'mydata').firstOrNull;

    List<Widget> body;
    switch (_page) {
      case 'lang':
        // .lang-list: флаг 30, название и ниже название на языке интерфейса, галочка у выбранного
        body = [
          Column(children: [
            for (var i = 0; i < langs.length; i++)
              _LangRow(
                l: langs[i],
                // второй строкой — название языка на языке интерфейса («Украинский», «Ukrainian»), как Intl.DisplayNames в вебе
                local: langs[i].code == currentLang ? '' : (langDisplayNames[currentLang]?[langs[i].code] ?? ''),
                on: langs[i].code == currentLang,
                last: i == langs.length - 1,
                onTap: () async {
                  await changeLanguage(ref, langs[i].code);
                  if (mounted) setState(() => _page = null);
                },
              ),
          ]),
        ];
      case 'menu':
        body = [
          Text(wide ? t('Отметьте, что показывать в меню ⋮. Остальное всегда есть в настройках.') : t('Отметьте, что показывать в разделе «Ещё» на нижней панели. Остальное всегда есть здесь, в настройках.'), style: TextStyle(fontSize: 14.7, height: 1.5, color: pal.muted)),
          for (final m in _menuItems)
            SwitchField(
              label: t(m.$2),
              hint: m.$3 == null ? null : t(m.$3!),
              value: menuFlag(s, m.$1),
              onChanged: (v) => ref.read(settingsProvider.notifier).set({
                'menu': {...((s.j['menu'] as Map?) ?? Settings.defaults['menu'] as Map).cast<String, dynamic>(), m.$1: v},
              }),
            ),
        ];
      case 'audio':
        // диктор и книги без интернета — от функции аудио (audioSettingsExtras)
        body = [for (final b in audioSettingsExtras) b(context, ref)];
      case 'selbar':
        body = [SelActionsEditor(pal: pal)];
      case 'icon':
        // значки сеткой; выбранный — плашкой акцента (без галочек)
        body = [
          Text(t('Значок сменится на главном экране, когда вы выйдете из приложения.'), style: TextStyle(fontSize: 14.7, height: 1.5, color: pal.muted)),
          const SizedBox(height: 14),
          LayoutBuilder(builder: (context, c) {
            final cols = c.maxWidth >= 520 ? 4 : 3;
            final w = (c.maxWidth - (cols - 1) * 10) / cols;
            return Wrap(spacing: 10, runSpacing: 10, children: [
              for (final (key, name) in appIcons)
                GestureDetector(
                  onTap: () {
                    setState(() => _icon = key);
                    setAppIcon(key);
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: w,
                    padding: const EdgeInsets.fromLTRB(8, 14, 8, 12),
                    decoration: BoxDecoration(
                      color: _icon == key ? mix(pal.accent, 0.14, pal.bg) : Colors.transparent,
                      border: Border.all(color: _icon == key ? pal.accent : pal.line, width: _icon == key ? 1.5 : 1),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(children: [
                      Container(
                        decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .14), blurRadius: 10, offset: const Offset(0, 3))]),
                        child: Image.asset(appIconAsset(key), width: 64, height: 64),
                      ),
                      const SizedBox(height: 10),
                      Text(t(name), textAlign: TextAlign.center, maxLines: 2, style: TextStyle(fontSize: 13.5, height: 1.25, fontWeight: _icon == key ? FontWeight.w600 : FontWeight.w400, color: _icon == key ? pal.text : pal.muted)),
                    ]),
                  ),
                ),
            ]);
          }),
        ];
      default:
        final rows = <Widget Function(bool last)>[
          // быстрые настройки — первой строкой: какие переключатели держать в «Ещё» под рукой
          (last) => PrefRow(icon: LucideIcons.pin, title: t('Быстрые настройки в «Ещё»'), sub: t('Выберите, какие настройки держать под рукой'), onTap: () => setState(() => _page = 'menu'), last: last),
          // «Language» по-английски — чтобы найти строку, даже если случайно выбран незнакомый язык
          (last) => PrefRow(
                icon: LucideIcons.globe,
                // .pref-row-flag: квадрат 38 с флажком 24 внутри
                leading: Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: mix(pal.accent, 0.12, pal.bg), borderRadius: BorderRadius.circular(11)),
                  child: Flag(lang.flag, size: 24),
                ),
                title: t('Язык'),
                sub: lang.name + (currentLang == 'ru' || currentLang == 'en' ? '' : ', Language'),
                value: lang.name,
                onTap: () => setState(() => _page = 'lang'),
                last: last,
              ),
          (last) => PrefRow(icon: LucideIcons.bookOpenCheck, title: t('Инструкция'), sub: t('Пошаговые подсказки'), onTap: () => openHelp(context), last: last),
          (last) => PrefRow(icon: LucideIcons.palette, title: t('Оформление'), sub: t('Тема, шрифт, размер букв'), onTap: () => openAppearance(context), last: last),
          if (appIconSupported)
            (last) => PrefRow(
                  icon: LucideIcons.appWindow,
                  // значком строки — сам выбранный значок
                  leading: ClipRRect(borderRadius: BorderRadius.circular(9), child: Image.asset(appIconAsset(_icon), width: 38, height: 38)),
                  title: t('Значок приложения'),
                  sub: t(appIcons.firstWhere((x) => x.$1 == _icon, orElse: () => appIcons.first).$2),
                  value: t(appIcons.firstWhere((x) => x.$1 == _icon, orElse: () => appIcons.first).$2),
                  onTap: () => setState(() => _page = 'icon'),
                  last: last,
                ),
          if (!wide) (last) => PrefRow(icon: LucideIcons.panelBottom, title: t('Кнопки выделения'), sub: t('Какие кнопки под выделенным стихом'), onTap: () => setState(() => _page = 'selbar'), last: last),
          (last) => PrefRow(icon: LucideIcons.ellipsisVertical, title: wide ? t('Меню ⋮') : t('Меню «Ещё»'), sub: wide ? t('Выбрать пункты меню') : t('Что показывать в разделе «Ещё»'), onTap: () => setState(() => _page = 'menu'), last: last),
          (last) => PrefRow(icon: LucideIcons.headphones, title: t('Аудио'), sub: t('Книги без интернета'), onTap: () => setState(() => _page = 'audio'), last: last),
          (last) => PrefRow(icon: LucideIcons.library, title: t('Библиотека модулей'), sub: t('Переводы, словари, аудиокниги'), onTap: () => openLibrary(context), last: last),
          if (myData != null) (last) => PrefRow(icon: LucideIcons.hardDrive, title: t('Мои данные'), sub: t('Сохранить и перенести на новый телефон'), onTap: () => myData.run(widget.opener, ref, 0), last: last),
          (last) => PrefRow(icon: LucideIcons.sparkles, title: t('Что нового'), sub: t('Последнее обновление'), onTap: () => openNews(context), last: last),
          // проверка плавности: графики кадров поверх приложения (красные полосы — кадр не успел)
          (last) => PrefRow(
                icon: LucideIcons.gauge,
                title: t('Частота кадров'),
                sub: t('Графики плавности поверх приложения'),
                value: s.j['perfOverlay'] == true ? t('вкл') : t('выкл'),
                onTap: () => ref.read(settingsProvider.notifier).set({'perfOverlay': s.j['perfOverlay'] != true}),
                last: last,
              ),
          if (Platform.isAndroid)
            (last) => PrefRow(
                  icon: LucideIcons.refreshCw,
                  title: _available ? t('Обновить приложение') : t('Проверить обновления'),
                  sub: _available ? t('Нажмите, чтобы обновить') : t('Колос, версия {v}', {'v': appVersion}),
                  onTap: _checking ? null : _check,
                  last: last,
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    if (_checking)
                      const Spin()
                    else ...[
                      if (_available)
                        Padding(
                          padding: const EdgeInsets.only(right: 14),
                          // .badge-new
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(color: const Color(0xffe0533d), borderRadius: BorderRadius.circular(99)),
                            child: Text(t('новая'), style: const TextStyle(color: Colors.white, fontSize: 11.8, fontWeight: FontWeight.w600)),
                          ),
                        ),
                      AIcon(ico(LucideIcons.chevronRight), size: 18, color: pal.muted),
                    ],
                  ]),
                ),
          (last) => PrefRow(icon: LucideIcons.info, title: t('О приложении'), sub: t('Переводы, словари, авторы'), onTap: () => openAbout(context), last: last),
        ];
        // стиль iPhone — одной скруглённой карточкой, как в «Настройках» iPhone
        body = iosStyleOf(ref)
            ? iosGroup([for (var i = 0; i < rows.length; i++) rows[i](i == rows.length - 1)], pal, 16)
            : [Column(children: [for (var i = 0; i < rows.length; i++) rows[i](i == rows.length - 1)])];
    }
    final key = ValueKey(_page ?? '');
    // переход в подменю и обратно — слайдом: вглубь новая страница въезжает справа, прежняя уходит влево; назад — наоборот
    final dir = _page != null ? 1.0 : -1.0;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      switchInCurve: Curves.fastOutSlowIn,
      switchOutCurve: Curves.fastOutSlowIn,
      layoutBuilder: (cur, prev) => Stack(children: [...prev, ?cur]),
      transitionBuilder: (child, anim) => ClipRect(
        child: SlideTransition(position: Tween(begin: Offset(child.key == key ? dir : -dir, 0), end: Offset.zero).animate(anim), child: child),
      ),
      child: AppSheet(key: key, title: title, onBack: _page == null ? null : () => setState(() => _page = null), children: body),
    );
  }
}

/// Строка выбора языка (.lang-row)
class _LangRow extends ConsumerWidget {
  const _LangRow({required this.l, required this.local, required this.on, required this.last, required this.onTap});
  final Lang l;
  final String local;
  final bool on, last;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = paletteOf(ref);
    // строка — от края до края окна (и подложка выбранного, и линия), отступ 20 — у содержимого
    return bleed(InkWell(
      onTap: onTap,
      // выбранный язык: подложка и галочка проявляются плавно
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        curve: Curves.fastOutSlowIn,
        constraints: const BoxConstraints(minHeight: 56),
        padding: const EdgeInsets.fromLTRB(20, 9, 20, 9),
        decoration: BoxDecoration(color: pal.accent.withValues(alpha: on ? 0.08 : 0), border: last ? null : Border(bottom: BorderSide(color: pal.line))),
        child: Row(children: [
          Flag(l.flag, size: 30),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(l.name, style: TextStyle(fontSize: 16.6, fontWeight: FontWeight.w600, color: pal.text)),
              if (local.isNotEmpty && local.toLowerCase() != l.name.toLowerCase()) Padding(padding: const EdgeInsets.only(top: 1), child: Text(local, style: TextStyle(fontSize: 13.4, color: pal.muted))),
            ]),
          ),
          AnimatedOpacity(
            duration: const Duration(milliseconds: 240),
            opacity: on ? 1 : 0,
            child: AnimatedScale(duration: const Duration(milliseconds: 240), curve: Curves.fastOutSlowIn, scale: on ? 1 : 0.6, child: AIcon(ico(LucideIcons.check), size: 20, color: pal.accent)),
          ),
        ]),
      ),
    ));
  }
}

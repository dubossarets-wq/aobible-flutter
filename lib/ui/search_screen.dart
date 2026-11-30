// Поиск слов и фраз по переводу панели (или по всем установленным переводам) — как SearchPanel.jsx в веб-версии.
// Ссылка вида «Ин 3:16» показывает карточку перехода, номер Стронга (G26, H7225) — карточку слова со всеми местами.
// Окно помнит последний поиск: запрос, настройки и история — в prefs (JSON, ключи веб-версии), результаты и
// прокрутка — в памяти до перезапуска.
import 'dart:convert';

import 'package:cupertino_native_better/cupertino_native_better.dart' show CNGlassEffectShape, LiquidGlassConfig, LiquidGlassContainer;
import 'package:flutter/cupertino.dart' show CupertinoIcons;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bible.dart';
import '../core/books.dart';
import '../core/i18n.dart';
import '../core/modules.dart';
import '../core/panes.dart';
import '../core/settings.dart';
import '../features/hub.dart';
import '../features/shell/fonts.dart' show readerTextStyle;
import 'glass.dart';
import 'ios_style.dart';
import 'kit.dart';
import '../core/rtl.dart';

const _page = 200;
const _originals = ['oshb', 'byz-rp2018'];

/// Номер Стронга в строке поиска: G26, H7225, «Г26», «Н7225»/«Е7225» (еврейский) или просто 3056 (оба Завета)
List<String>? strongQuery(String q) {
  final m = RegExp(r'^\s*([HGhgНнГгЕе]?)\s*0*(\d{1,4})\s*$').firstMatch(q);
  if (m == null || int.parse(m.group(2)!) == 0) return null;
  final l = m.group(1)!.toUpperCase();
  final n = int.parse(m.group(2)!);
  final pre = l == 'G' || l == 'Г' ? ['G'] : l.isNotEmpty ? ['H'] : ['H', 'G'];
  return [for (final x in pre) '$x$n'];
}

/// Короткое имя модуля для метки у результата (moduleShort.js)
String shortName(InstalledModule m) {
  final n = m.name.trim();
  return n.runes.length <= 6 ? n : String.fromCharCodes(n.split(RegExp(r'\s+')).first.runes.take(6));
}

// Настройки поиска — JSON-строки, как в localStorage веб-версии (перенос из старого приложения их подхватывает)
T _load<T>(String key, T def) {
  try {
    final v = prefs.getString(key);
    return v == null ? def : jsonDecode(v) as T;
  } catch (_) {
    return def;
  }
}

void _save(String key, Object value) => prefs.setString(key, jsonEncode(value));

String _savedQuery() {
  final v = prefs.getString('searchQuery') ?? '';
  // старый формат — JSON-строка
  if (v.startsWith('"')) {
    try {
      return jsonDecode(v) as String;
    } catch (_) {}
  }
  return v;
}

/// Последний законченный поиск: при повторном открытии — те же результаты и та же прокрутка
class _Memo {
  _Memo(this.key);
  final String key;
  final List<SearchHit> hits = [];
  final List<String> mods = []; // перевод каждого результата
  List<SearchSuggestion> near = const []; // «Возможно, вы искали»
  int shown = _page;
  double scroll = 0;
}

_Memo? _memo;

/// fromTab — открыто вкладкой поиска нижнего меню: клавиатура открывается сразу
Future<void> openSearch(BuildContext context, int pane, {String? query, String? scope, bool fromTab = false}) =>
    showAobSheet(context, builder: (_) => SearchSheet(pane: pane, query: query, scope: scope, fromTab: fromTab), tab: 'search', underKeyboard: true);

class SearchSheet extends ConsumerStatefulWidget {
  const SearchSheet({super.key, required this.pane, this.query, this.scope, this.fromTab = false});
  final int pane;
  final bool fromTab;
  final String? query; // явный запрос при открытии (например, из словаря) важнее сохранённого
  final String? scope;
  @override
  ConsumerState<SearchSheet> createState() => _SearchSheetState();
}

class _RefHit {
  _RefHit(this.ref, this.text);
  final VerseRef ref;
  final String? text;
}

class _SearchSheetState extends ConsumerState<SearchSheet> {
  late final _q = TextEditingController(text: widget.query ?? _savedQuery());
  final _focus = FocusNode();
  final _scroll = ScrollController();
  String _scope = _load('searchScope', 'all');
  bool _whole = _load('searchWhole', false);
  bool _ordered = _load('searchOrdered', false); // слова в заданном порядке (иначе — в любом порядке и с пропусками)
  bool _allMods = _load('searchAllModules', false);
  bool _withOrig = _load('searchOriginals', false);
  List<String> _history = _load<List>('searchHistory', const []).whereType<String>().toList();

  List<SearchHit>? _hits;
  List<String> _hitMods = const [];
  List<SearchSuggestion> _near = const []; // ничего не нашлось — запросы с исправленными словами
  int _shown = _page;
  String _ran = '';
  String? _shownKey; // условия, чьи результаты сейчас на экране
  ({double p, String label})? _progress;
  _RefHit? _refHit;
  List<String>? _strongHit;
  int _gen = 0; // поколение поиска: результат устаревшего не показываем
  Future<void>? _timer;

  @override
  void initState() {
    super.initState();
    if (widget.query != null && ['all', 'OT', 'NT', 'book'].contains(widget.scope)) _scope = widget.scope!;
    _focus.addListener(() => setState(() {}));
    Hub.focusSearch = _focusField;
    // текст перевода для поиска готовится сразу — к первому запросу он уже в памяти
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      for (final m in _targets) {
        warmSearch(m.id);
      }
    });
    final restored = _memo != null && _memo!.key == _keyOf(_q.text.trim()) ? _memo : null;
    if (restored != null) {
      _hits = restored.hits;
      _hitMods = restored.mods;
      _near = restored.near;
      _shown = restored.shown;
      _ran = _q.text.trim();
      _shownKey = restored.key;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (_scroll.hasClients) _scroll.jumpTo(restored.scroll.clamp(0, _scroll.position.maxScrollExtent));
      });
    } else {
      _schedule();
    }
    _scroll.addListener(() {
      if (_memo != null && _memo!.key == _shownKey) _memo!.scroll = _scroll.offset;
    });
    // На телефоне при восстановленных результатах клавиатуру не открываем — она закрыла бы список; открыли вкладкой
    // поиска — открываем всегда (как поле вкладки поиска iOS)
    Future.delayed(const Duration(milliseconds: 220), () {
      if (mounted && (widget.fromTab || restored == null)) _focus.requestFocus();
    });
  }

  void _focusField() {
    if (mounted) _focus.requestFocus();
  }

  // окно поиска уходит (смена вкладки, переход к найденному, свайп назад) — клавиатура уходит вместе с ним
  @override
  void deactivate() {
    if (_focus.hasFocus) hideKeyboard();
    super.deactivate();
  }

  @override
  void dispose() {
    if (Hub.focusSearch == _focusField) Hub.focusSearch = null;
    _gen++;
    final q = _q.text.trim();
    prefs.setString('searchQuery', _q.text);
    // Запрос, по которому что-то нашлось, — в историю, даже если результат не открывали
    if (q.length > 1 && (_memo?.hits.isNotEmpty ?? false)) {
      _save('searchHistory', [q, ..._load<List>('searchHistory', const []).where((x) => x != q)].take(50).toList());
    }
    _q.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  /// Куда открыть найденное: номер окна (по умолчанию — окно, из шапки которого открыли поиск, или с которым работали
  /// последним) либо «Новое» окно. Переводом и книгой поиск тоже следует за выбранным окном
  late int _target = widget.pane;
  bool _toNew = false;

  PaneState get _pane {
    final l = ref.read(panesProvider);
    return l[_target.clamp(0, l.length - 1)];
  }

  /// Окно, куда пойдёт результат: выбранное либо только что созданное новое
  int _openIndex() {
    final n = ref.read(panesProvider.notifier);
    final len = ref.read(panesProvider).length;
    if (_toNew && len < maxPanes) {
      n.addPane();
      return ref.read(panesProvider).length - 1;
    }
    return _target.clamp(0, len - 1);
  }
  List<InstalledModule> get _bibles => ModuleStore.instance.bibles.where((m) => m.features['helper'] != true).toList();
  InstalledModule? get _module => ModuleStore.instance.get(_pane.moduleId) ?? (_bibles.isEmpty ? null : _bibles.first);

  // Переключатель «Во всех модулях» виден, только когда кроме открытого есть ещё хотя бы один перевод (не оригинал)
  bool get _canAll {
    final m = _module;
    return m != null && _bibles.any((b) => b.id != m.id && !_originals.contains(b.id));
  }

  bool get _hasOrig => _bibles.any((b) => _originals.contains(b.id));

  /// «Во всех модулях»: открытый перевод первым, затем переводы того же языка, затем остальные
  List<InstalledModule> get _targets {
    final m = _module;
    if (m == null) return const [];
    if (!_allMods || !_canAll) return [m];
    final rest = _bibles.where((b) => b.id != m.id && (_withOrig || !_originals.contains(b.id))).toList();
    int same(InstalledModule b) => b.language == m.language ? 0 : 1;
    rest.sort((a, b) => same(a) - same(b));
    return [m, ...rest];
  }

  String _keyOf(String q) => jsonEncode([q, _scope, _scope == 'book' ? _pane.ref.book : '', _whole, _ordered, _targets.map((m) => m.id).join(',')]);

  /// Книги перевода в выбранной части Библии (null — все)
  Set<String>? _books(String moduleId) {
    if (_scope == 'all') return null;
    if (_scope == 'book') return {_pane.ref.book};
    return {
      for (final b in bookList(moduleId))
        if (Books.instance.meta(b['id'] as String).testament == _scope) b['id'] as String,
    };
  }

  bool Function(VerseRef r)? get _strongFilter => switch (_scope) {
        'all' => null,
        'book' => (r) => r.book == _pane.ref.book,
        _ => (r) => Books.instance.meta(r.book).testament == _scope,
      };

  // Поиск по мере ввода: короткая пауза после нажатия клавиши, прежний поиск отменяется
  void _schedule() {
    final q = _q.text.trim();
    final t0 = Future<void>.delayed(Duration(milliseconds: q.length < 3 ? 260 : 150));
    _timer = t0;
    t0.then((_) {
      if (mounted && identical(_timer, t0)) _update();
    });
  }

  void _stop() {
    _gen++;
    _shownKey = null;
    _hits = null;
    _near = const [];
    _progress = null;
    _ran = '';
  }

  void _update() {
    final q = _q.text.trim();
    final key = _keyOf(q);
    if (key == _shownKey) return; // эти результаты уже на экране
    final sq = strongQuery(q);
    if (sq != null) {
      setState(() {
        _stop();
        _refHit = null;
        _strongHit = sq;
      });
      return;
    }
    _strongHit = null;
    // Ссылка («Ин 3 6», «Быт 1:1») вместо поиска показывает карточку перехода с текстом стиха
    final m = _module;
    final r = RegExp(r'\d').hasMatch(q) ? Books.instance.parseHuman(q) : null;
    if (r != null && m != null && bookList(m.id).any((b) => b['id'] == r.book)) {
      setState(() {
        _stop();
        _refHit = _RefHit(r, verseAt(m.id, r));
      });
      return;
    }
    _refHit = null;
    if (q.length < 2) return setState(_stop);
    // Вернулись к последнему законченному поиску — без повторного перебора
    if (_memo != null && _memo!.key == key) {
      setState(() {
        _gen++;
        _shownKey = key;
        _progress = null;
        _ran = q;
        _shown = _memo!.shown;
        _hits = _memo!.hits;
        _hitMods = _memo!.mods;
        _near = _memo!.near;
      });
      return;
    }
    _run(q, key);
  }

  Future<void> _run(String q, String key) async {
    final gen = ++_gen;
    final list = _targets;
    final memo = _Memo(key);
    setState(() {
      _shownKey = key;
      _hits = memo.hits;
      _hitMods = memo.mods;
      _near = const [];
      _shown = _page;
      _ran = q;
      _progress = (p: 0, label: t('Поиск…'));
    });
    // Переводы — по одному, каждый в отдельном потоке: результаты идут в порядке Библии, интерфейс не замирает
    for (var i = 0; i < list.length; i++) {
      final m = list[i];
      if (list.length > 1) setState(() => _progress = (p: i / list.length, label: shortName(m)));
      List<SearchHit> found;
      try {
        found = await searchText(m.id, q, books: _books(m.id), wholeWord: _whole, ordered: _ordered);
      } catch (_) {
        continue; // перевод недоступен — ищем в остальных
      }
      if (!mounted || gen != _gen) return;
      setState(() {
        memo.hits.addAll(found);
        memo.mods.addAll(List.filled(found.length, m.id));
      });
    }
    if (!mounted || gen != _gen) return;
    _memo = memo;
    setState(() => _progress = null);
    // ничего не нашлось — ищем исправления опечаток (в отдельном потоке; словарь слов перевода строится заново)
    if (memo.hits.isEmpty) {
      List<SearchSuggestion> near;
      try {
        near = await suggestSearch([for (final m in list) (m.id, _books(m.id))], q, wholeWord: _whole, ordered: _ordered);
      } catch (_) {
        return;
      }
      if (!mounted || gen != _gen) return;
      memo.near = near;
      setState(() => _near = near);
    }
  }

  void _remember(String q) {
    if (q.isEmpty) return;
    setState(() => _history = [q, ..._history.where((x) => x != q)].take(50).toList());
    _save('searchHistory', _history);
  }

  Widget _nearRow(Palette pal, SearchSuggestion s) => InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: () => _setQuery(s.query),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 4),
          child: Row(children: [
            AIcon(ico(LucideIcons.search), size: 16, color: pal.muted),
            const SizedBox(width: 10),
            Expanded(child: Text(s.query, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, color: pal.accent))),
            Text('${s.count}', style: TextStyle(fontSize: 14, color: pal.muted)),
          ]),
        ),
      );

  void _setQuery(String q) {
    _q.value = TextEditingValue(text: q, selection: TextSelection.collapsed(offset: q.length));
    setState(() {});
    _schedule();
  }

  // Крестик в поле: стирает запрос и результаты, курсор остаётся в поле
  void _clear() {
    _memo = null;
    _q.clear();
    setState(() {
      _stop();
      _refHit = null;
      _strongHit = null;
    });
    _focus.requestFocus();
  }

  void _goRef(VerseRef r) {
    _remember(_q.text.trim());
    closeToReader(context); // сразу в Библию
    ref.read(panesProvider.notifier).navigate(_openIndex(), r);
  }

  void _submit() {
    final q = _q.text.trim();
    if (q.isEmpty) return;
    if (_refHit != null) return _goRef(_refHit!.ref);
    _remember(q);
    _focus.unfocus();
  }

  // Место из другого перевода открывается в этом переводе
  void _open(SearchHit h, String moduleId) {
    _remember(_ran);
    closeToReader(context);
    final n = ref.read(panesProvider.notifier);
    final to = _openIndex();
    if (moduleId != ref.read(panesProvider)[to].moduleId && ModuleStore.instance.get(moduleId) != null) n.setModule(to, moduleId);
    n.navigate(to, h.ref, highlight: _ran.isEmpty ? null : _ran);
  }

  Future<void> _copy(SearchHit h) async {
    final label = Books.instance.formatRef(h.ref.book, h.ref.chapter, h.ref.verse);
    await Clipboard.setData(ClipboardData(text: '"${h.snippet.replaceAll(RegExp(r'\s+'), ' ').trim()}" - $label'));
    Hub.toast(t('Стих скопирован'));
  }

  // Убрать запрос из истории — с «Отменить»
  void _forget(String h) {
    final i = _history.indexOf(h);
    setState(() => _history = _history.where((x) => x != h).toList());
    _save('searchHistory', _history);
    Hub.toast(t('Убрано из истории'), actionLabel: t('Отменить'), action: () {
      if (!mounted || _history.contains(h)) return;
      setState(() => _history = [..._history.take(i), h, ..._history.skip(i)]);
      _save('searchHistory', _history);
    });
  }

  void _setOption(String key, Object v, VoidCallback apply) {
    setState(apply);
    _save(key, v);
    _schedule();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final pal = settings.palette;
    final m = _module;
    final targets = _targets;
    final multi = targets.length > 1;
    final hits = _hits;
    final re = _ran.isEmpty ? null : QueryMatcher(_ran, wholeWord: _whole).highlight;
    final textStyle = readerTextStyle(settings, size: 16).copyWith(color: pal.text, height: 1.5);
    const gap = SizedBox(height: 12);

    // поле поиска — отдельно, закреплённой шапкой (ниже); под ним всё, что уезжает при прокрутке
    final top = <Widget>[
      // несколько окон — куда открывать найденное (по умолчанию то, с которым работали последним)
      if (ref.watch(panesProvider.select((l) => l.length)) > 1) ...[
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(t('Открывать в окне'), style: TextStyle(fontSize: 13.2, fontWeight: FontWeight.w600, color: paletteOf(ref).muted)),
        ),
        Builder(builder: (context) {
          final list = ref.read(panesProvider);
          final compact = list.length > 3;
          return Segmented<int>(
            options: [
              for (final (i, p) in list.indexed) (i, compact ? '${i + 1}' : '${i + 1} · ${ModuleStore.instance.get(p.moduleId)?.name ?? ''}'),
              if (list.length < maxPanes) (-1, compact ? '+' : t('Новое')),
            ],
            value: _toNew ? -1 : _target.clamp(0, list.length - 1),
            onChanged: (v) => setState(() {
              _toNew = v == -1;
              if (v != -1) _target = v;
            }),
          );
        }),
        gap,
      ],
      // название книги — целиком, если помещается в строку («Сирах», «Руфь»); нет — сокращённое («1Фес»)
      LayoutBuilder(builder: (context, c) {
        final meta = Books.instance.meta(_pane.ref.book);
        final fixed = [t('Вся Библия'), t('ВЗ'), t('НЗ')];
        final style = const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600);
        final scale = MediaQuery.textScalerOf(context);
        double w(String s) {
          final tp = TextPainter(text: TextSpan(text: s, style: style), textDirection: TextDirection.ltr, maxLines: 1, textScaler: scale)..layout();
          final r = tp.width + 16.5 + 2; // поля варианта и промежуток
          tp.dispose();
          return r;
        }

        final rest = fixed.fold<double>(0, (a, s) => a + w(s)) + 6;
        final book = rest + w(meta.name) <= c.maxWidth ? meta.name : meta.short;
        return Segmented<String>(
          options: [('all', fixed[0]), ('OT', fixed[1]), ('NT', fixed[2]), ('book', book)],
          value: _scope,
          onChanged: (v) => _setOption('searchScope', v, () => _scope = v),
        );
      }),
      gap,
      // стиль iPhone: переключатели — одной карточкой, без пояснений под каждым (верх окна поиска компактнее:
      // с клавиатурой виднее найденное)
      SwitchRow(
        label: t('Только целые слова'),
        hint: iosUiNow ? null : t('Иначе «свет» найдёт и «светильник»'),
        value: _whole,
        onChanged: (v) => _setOption('searchWhole', v, () => _whole = v),
      ),
      SwitchRow(
        label: t('Слова в заданном порядке'),
        value: _ordered,
        onChanged: (v) => _setOption('searchOrdered', v, () => _ordered = v),
      ),
      if (_canAll)
        SwitchRow(
          label: t('Во всех модулях'),
          hint: iosUiNow ? null : t('Искать во всех установленных переводах. У каждого места — метка перевода.'),
          value: _allMods,
          onChanged: (v) => _setOption('searchAllModules', v, () => _allMods = v),
        ),
      // «И в оригиналах» — под включённым «Во всех модулях», раскрывается плавно
      if (_canAll && _hasOrig && iosUiNow && _allMods)
        SwitchRow(
          label: t('И в оригиналах'),
          value: _withOrig,
          onChanged: (v) => _setOption('searchOriginals', v, () => _withOrig = v),
        ),
      if (_canAll && _hasOrig && !iosUiNow)
        Reveal(
          open: _allMods,
          child: SwitchRow(
            label: t('И в оригиналах'),
            hint: t('Еврейский и греческий текст — для поиска слов на иврите и греческом.'),
            value: _withOrig,
            onChanged: (v) => _setOption('searchOriginals', v, () => _withOrig = v),
          ),
        ),
      if (_refHit != null) ...[gap, _refCard(pal, textStyle, m)],
      if (_strongHit != null && Hub.strongSearchCard != null)
        for (final num in _strongHit!) ...[
          gap,
          Hub.strongSearchCard!(context, ref, _target, num, _strongFilter, _goRef, () => _remember(_q.text.trim())),
        ],
      if (hits == null && _refHit == null && _strongHit == null && _history.isNotEmpty) ...[gap, ..._historyList(pal)],
      if (hits != null) ...[
        gap,
        Row(children: [
          Expanded(
            child: Text(
              t('Найдено: {n}', {'n': '${hits.length}'}) +
                  (_progress == null && hits.isEmpty ? ' — ${t('попробуйте другую форму слова или отключите «целые слова».')}' : ''),
              style: TextStyle(fontSize: 14, color: pal.muted),
            ),
          ),
        ]),
        // слово с опечаткой: близкие слова перевода, у которых есть результаты
        if (hits.isEmpty && _progress == null && _near.isNotEmpty) ...[
          gap,
          Text(t('Возможно, вы искали'), style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: pal.muted)),
          for (final s in _near) _nearRow(pal, s),
        ],
      ],
    ];

    final count = hits == null ? 0 : (hits.length < _shown ? hits.length : _shown);
    final more = hits != null && hits.length > _shown;
    Widget results() => SliverList.builder(
          itemCount: 1 + count + (more ? 1 : 0),
          itemBuilder: (context, i) {
            if (i == 0) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: iosUiNow ? iosGroup([for (final w in top) if (w is! SizedBox) w], pal, 16, gap: 0) : top);
            if (i == count + 1) {
              return Padding(
                padding: const EdgeInsets.only(top: 12),
                child: AobButton(
                  label: t('Показать ещё ({n})', {'n': '${hits!.length - _shown}'}),
                  wide: true,
                  onTap: () {
                    setState(() => _shown += _page);
                    if (_memo != null && _memo!.key == _shownKey) _memo!.shown = _shown;
                  },
                ),
              );
            }
            final mod = multi ? ModuleStore.instance.get(_hitMods[i - 1]) : null;
            return _resultRow(pal, textStyle, hits![i - 1], mod, re);
          },
        );
    // Стиль iPhone: строка ввода — внизу, как в «Сообщениях»: капсула над клавиатурой (или над нижним меню);
    // выбор области, переключатели и найденное — над ней
    if (iosStyleOf(ref)) {
      return AobSheet(
        title: t('Поиск'),
        subtitle: m == null || iosUiNow ? null : (multi ? '${t('Во всех модулях')} · ${targets.length}' : '${m.name} · ${m.title}'),
        scroll: false,
        padding: EdgeInsets.zero,
        child: Builder(builder: (bc) {
          // поле поиска — над нижним меню, с клавиатурой — над ней (меню остаётся на месте, под клавиатурой)
          final kb = SheetKeyboard.of(bc);
          return ValueListenableBuilder<double>(
            valueListenable: tabBarInset,
            builder: (_, tabs, _) {
              // зазор до меню — такой же, как до клавиатуры (~10 pt; по снимкам с iPhone): верх системной капсулы меню
              // на 8 pt выше её расчётной высоты
              final gap = kb > 0 ? kb + 8 : (tabs > 0 ? tabs + (nativeGlass ? 18 : 6) : iosEdge);
              return Stack(children: [
                Positioned.fill(
                  // касание или свайп по странице — клавиатура уходит, поле опускается к меню
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerDown: (_) {
                      if (_focus.hasFocus) _focus.unfocus();
                    },
                    child: CustomScrollView(
                      controller: _scroll,
                      // тянется и короткий список (иначе свайп по нему ничего не делал)
                      physics: const AlwaysScrollableScrollPhysics(),
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      slivers: [SliverPadding(padding: EdgeInsets.fromLTRB(16, 4, 16, 16 + _iosFieldH + gap), sliver: results())],
                    ),
                  ),
                ),
                Positioned(left: iosEdge, right: iosEdge, bottom: gap, child: _iosField(pal)),
              ]);
            },
          );
        }),
      );
    }
    return AobSheet(
      title: t('Поиск'),
      subtitle: m == null || iosUiNow ? null : (multi ? '${t('Во всех модулях')} · ${targets.length}' : '${m.name} · ${m.title}'),
      scroll: false,
      padding: EdgeInsets.zero,
      // При прокрутке поле поиска прилипает к верху окна и становится ниже (46 → 38); выбор области,
      // переключатели и найденное уезжают под него
      child: Builder(builder: (bc) => CustomScrollView(
        controller: _scroll,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverPersistentHeader(pinned: true, delegate: _StickyForm(pal: pal, form: (h) => _form(pal, height: h))),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(16, 4, 16, 20 + MediaQuery.paddingOf(bc).bottom),
            sliver: SliverList.builder(
              itemCount: 1 + count + (more ? 1 : 0),
              itemBuilder: (context, i) {
                if (i == 0) return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: iosUiNow ? iosGroup([for (final w in top) if (w is! SizedBox) w], pal, 16, gap: 0) : top);
                if (i == count + 1) {
                  return Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: AobButton(
                      label: t('Показать ещё ({n})', {'n': '${hits!.length - _shown}'}),
                      wide: true,
                      onTap: () {
                        setState(() => _shown += _page);
                        if (_memo != null && _memo!.key == _shownKey) _memo!.shown = _shown;
                      },
                    ),
                  );
                }
                final mod = multi ? ModuleStore.instance.get(_hitMods[i - 1]) : null;
                return _resultRow(pal, textStyle, hits![i - 1], mod, re);
              },
            ),
          ),
        ],
      )),
    );
  }

  // поле поиска над нижним меню — стеклянная капсула
  static const _iosFieldH = 48.0;

  // Поле поиска в стиле iPhone — стеклянная капсула над нижним меню: лупа, текст, круглый крестик. Нажатие мимо поля
  // убирает клавиатуру — поле опускается обратно к меню
  Widget _iosField(Palette pal) {
    final field = SizedBox(
      height: _iosFieldH,
      child: Row(children: [
        Padding(padding: const EdgeInsets.only(left: 16), child: AIcon(CupertinoIcons.search, size: 18, color: pal.muted)),
        Expanded(
          child: BareField(
            controller: _q,
            focusNode: _focus,
            textInputAction: TextInputAction.search,
            onChanged: (_) {
              setState(() {});
              _schedule();
            },
            onSubmitted: (_) => _submit(),
            onTapOutside: (_) => _focus.unfocus(),
            hint: t('Слово, Ин 3:16 или G26'),
            style: TextStyle(fontSize: 17, height: 1.25, color: pal.text),
            hintColor: pal.muted,
            cursorColor: pal.accent,
            padding: const EdgeInsets.fromLTRB(8, 0, 4, 0),
          ),
        ),
        if (_q.text.isNotEmpty)
          Padding(padding: const EdgeInsets.only(right: 8), child: IconBtn(icon: CupertinoIcons.xmark_circle_fill, subtle: true, size: 18, tooltip: t('Очистить'), onTap: _clear))
        else
          const SizedBox(width: 14),
      ]),
    );
    // нажатия по всей капсуле (и по крестику) — не «мимо поля»
    return TextFieldTapRegion(
      child: nativeGlass
          ? LiquidGlassContainer(config: const LiquidGlassConfig(shape: CNGlassEffectShape.capsule), autoHideOnModal: false, child: field)
          : DecoratedBox(decoration: ShapeDecoration(color: iosCardAt(pal, false), shape: const StadiumBorder()), child: field),
    );
  }

  // Поле запроса с крестиком и тёмная квадратная кнопка «Найти» (.search-form)
  Widget _form(Palette pal, {double height = 46}) {
    final focused = _focus.hasFocus;
    // стиль iPhone: как строка поиска iOS — серая заливка без рамки, лупа внутри слева, круглый крестик справа;
    // отдельной кнопки «Найти» нет (поиск идёт по мере набора и по кнопке клавиатуры)
    final ios = iosStyleOf(ref);
    // высота не анимируется (при прокрутке поле ужимается вместе с пальцем); плавно меняется только рамка фокуса
    return SizedBox(
      height: height,
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Expanded(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: ios
              ? BoxDecoration(color: iosFill(pal), borderRadius: BorderRadius.circular(height / 2), border: Border.all(color: pal.line, width: 0.5))
              : BoxDecoration(
                  color: pal.bg,
                  borderRadius: BorderRadius.circular(kRadius * 0.75),
                  border: Border.all(color: focused ? pal.accent : pal.line),
                  boxShadow: focused ? [BoxShadow(color: pal.accent.withValues(alpha: 0.22), spreadRadius: 3)] : null,
                ),
          child: Row(children: [
            if (ios) Padding(padding: const EdgeInsets.only(left: 8), child: Icon(CupertinoIcons.search, size: 18, color: pal.muted)),
            Expanded(
              child: BareField(
                controller: _q,
                focusNode: _focus,
                textInputAction: TextInputAction.search,
                onChanged: (_) {
                  setState(() {});
                  _schedule();
                },
                onSubmitted: (_) => _submit(),
                hint: t('Слово, Ин 3:16 или G26'),
                style: TextStyle(fontSize: ios ? 17 : 16, height: 1.25, color: pal.text),
                hintColor: pal.muted,
                cursorColor: pal.accent,
                padding: EdgeInsets.fromLTRB(ios ? 6 : 12, 0, 4, 0),
              ),
            ),
            if (_q.text.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 3),
                child: ios
                    ? IconBtn(icon: CupertinoIcons.xmark_circle_fill, subtle: true, size: 18, tooltip: t('Очистить'), onTap: _clear)
                    : IconBtn(icon: LucideIcons.x, subtle: true, size: 18, tooltip: t('Очистить'), onTap: _clear),
              ),
          ]),
        ),
      ),
      if (!ios) const SizedBox(width: 8),
      if (!ios) Tooltip(
        message: t('Найти'),
        child: Material(
          color: pal.accent,
          borderRadius: BorderRadius.circular(kRadius * 0.75),
          clipBehavior: Clip.antiAlias,
          child: InkWell(onTap: _submit, child: SizedBox(width: height, height: height, child: AIcon(ico(LucideIcons.search), size: 18, color: pal.onAccent))),
        ),
      ),
    ]),
    );
  }

  // Карточка перехода по ссылке (.ref-hit)
  Widget _refCard(Palette pal, TextStyle textStyle, InstalledModule? m) {
    final r = _refHit!;
    final b = Books.instance.meta(r.ref.book);
    return Material(
      color: iosUiNow ? mix(pal.accent, 0.12, iosCardAt(pal, false)) : mix(pal.accent, 0.07, pal.bg),
      shape: iosUiNow ? RoundedSuperellipseBorder(borderRadius: BorderRadius.circular(iosRadius)) : RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius), side: BorderSide(color: mix(pal.accent, 0.45, pal.line))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _goRef(r.ref),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              AIcon(ico(LucideIcons.cornerDownLeft), size: 15, color: pal.accent),
              const SizedBox(width: 6),
              Flexible(
                child: Text(t('Перейти: {ref}', {'ref': '${b.name} ${r.ref.chapter}:${r.ref.verse}'}), style: TextStyle(fontWeight: FontWeight.w700, color: pal.accent)),
              ),
            ]),
            const SizedBox(height: 4),
            r.text != null
                ? Text(r.text!, style: textStyle, textDirection: textDirOf(r.text!))
                : Text(t('В переводе {module} нет такого стиха.', {'module': m?.name ?? ''}), style: TextStyle(color: pal.muted)),
          ]),
        ),
      ),
    );
  }

  /// Сколько недавних запросов видно сразу; «Раскрыть все» — до 50
  bool _historyOpen = false;

  List<Widget> _historyList(Palette pal) => iosUiNow
      // стиль iPhone — как недавние книги в «Перейти»: значок истории и запросы маленькими капсулами; не поместившиеся
      // переносятся на следующую строку; видно 20, «Раскрыть все» — до 50; долгое нажатие убирает запрос из истории
      ? [
          Wrap(spacing: 6, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Padding(padding: const EdgeInsets.only(left: 2, right: 4), child: Tooltip(message: t('Недавние'), child: AIcon(ico(LucideIcons.history), size: 16, color: pal.muted))),
            for (final h in _history.take(_historyOpen ? 50 : 20))
              Material(
                color: iosCardAt(pal, false),
                shape: const StadiumBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: () {
                    _setQuery(h);
                    _remember(h);
                  },
                  onLongPress: () {
                    HapticFeedback.selectionClick();
                    _forget(h);
                  },
                  child: Container(
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Align(
                      widthFactor: 1,
                      child: Text(h, maxLines: 1, style: TextStyle(fontSize: 13.4, height: 1.2, leadingDistribution: TextLeadingDistribution.even, fontWeight: FontWeight.w600, color: pal.text)),
                    ),
                  ),
                ),
              ),
          ]),
          if (_history.length > 20)
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => setState(() => _historyOpen = !_historyOpen),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text(_historyOpen ? t('Свернуть') : '${t('Раскрыть все')} · ${_history.length > 50 ? 50 : _history.length}', style: TextStyle(fontSize: 14.1, fontWeight: FontWeight.w600, color: pal.accent)),
                  const SizedBox(width: 4),
                  AnimatedRotation(turns: _historyOpen ? 0.5 : 0, duration: const Duration(milliseconds: 200), child: AIcon(ico(LucideIcons.chevronDown), size: 16, color: pal.accent)),
                ]),
              ),
            ),
        ]
      : [
        GroupTitle(t('Недавние')),
        // строки — от края до края окна (и красная полоса удаления), отступ 20 — у содержимого
        for (final h in _history)
          bleed(Dismissible(
            key: ValueKey('sh-$h'),
            direction: DismissDirection.endToStart,
            background: Container(
              color: const Color(0xffd1342b),
              alignment: Alignment.centerRight,
              padding: const EdgeInsets.only(right: 20),
              child: AIcon(ico(LucideIcons.trash2), size: 18, color: Colors.white),
            ),
            onDismissed: (_) => _forget(h),
            child: Material(
              color: pal.panel,
              child: InkWell(
                onTap: () {
                  _setQuery(h);
                  _remember(h);
                },
                child: Container(
                  // справа 12: у кнопки 32 значок 16 — его край приходится на 20
                  padding: const EdgeInsets.only(left: 20, right: 12),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: pal.line))),
                  child: Row(children: [
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 4, top: 12, bottom: 12),
                        child: Row(children: [
                          AIcon(ico(LucideIcons.clock), size: 16, color: pal.muted),
                          const SizedBox(width: 12),
                          Expanded(child: Text(h, maxLines: 1, softWrap: false, overflow: TextOverflow.clip, style: TextStyle(fontSize: 15, color: pal.text))),
                        ]),
                      ),
                    ),
                    IconBtn(icon: LucideIcons.x, subtle: true, size: 16, tooltip: t('Убрать из истории'), onTap: () => _forget(h)),
                  ]),
                ),
              ),
            ),
          )),
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Align(
            alignment: Alignment.centerLeft,
            child: AobButton(
              block: true,
              label: t('Очистить историю'),
              small: true,
              onTap: () {
                setState(() => _history = []);
                _save('searchHistory', <String>[]);
              },
            ),
          ),
        ),
      ];

  // Строка результата (.result-row): ссылка, метка перевода, текст с подсветкой, справа «Копировать»
  Widget _resultRow(Palette pal, TextStyle textStyle, SearchHit h, InstalledModule? mod, RegExp? re) {
    final label = Books.instance.formatRef(h.ref.book, h.ref.chapter, h.ref.verse);
    // строка — от края до края окна, отступ 20 — у содержимого; кнопка — на 12 от края (значок — на 20)
    return bleed(Stack(children: [
      InkWell(
        onTap: () => _open(h, mod?.id ?? _pane.moduleId),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(20, 11, 56, 11),
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: pal.line))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Flexible(child: Text(label, style: TextStyle(fontSize: 14.7, fontWeight: FontWeight.w700, color: pal.accent))),
              if (mod != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                  decoration: BoxDecoration(color: pal.panel, border: Border.all(color: pal.line), borderRadius: BorderRadius.circular(6)),
                  child: Text(shortName(mod), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.2, height: 1.2, color: pal.muted)),
                ),
              ],
            ]),
            const SizedBox(height: 3),
            Text.rich(_highlight(h.snippet, re, pal), style: textStyle, textDirection: textDirOf(h.snippet)),
          ]),
        ),
      ),
      Positioned(top: 5, right: 12, child: IconBtn(icon: LucideIcons.copy, subtle: true, size: 16, tooltip: t('Копировать'), onTap: () => _copy(h))),
    ]));
  }

  // Найденное — подсветкой (mark): ровно то, что совпало с запросом
  TextSpan _highlight(String text, RegExp? re, Palette pal) {
    if (re == null) return TextSpan(text: text);
    final out = <TextSpan>[];
    var pos = 0;
    for (final m in re.allMatches(text)) {
      if (m.end == m.start) break;
      if (m.start > pos) out.add(TextSpan(text: text.substring(pos, m.start)));
      out.add(TextSpan(text: m.group(0), style: TextStyle(backgroundColor: pal.hl)));
      pos = m.end;
    }
    if (pos < text.length) out.add(TextSpan(text: text.substring(pos)));
    return TextSpan(children: out);
  }
}

/// Закреплённая шапка окна поиска: поле с кнопкой «Найти». В покое — 46 px и отступы 12 / 8; при прокрутке плавно
/// ужимается до 38 px и отступов 6 / 6, снизу проявляется тонкая линия — найденное уходит под неё
class _StickyForm extends SliverPersistentHeaderDelegate {
  _StickyForm({required this.pal, required this.form});
  final Palette pal;
  final Widget Function(double height) form;
  static const _max = 12 + 46 + 8.0, _min = 6 + 38 + 6.0;
  @override
  double get maxExtent => _max;
  @override
  double get minExtent => _min;
  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final k = (shrinkOffset / (_max - _min)).clamp(0.0, 1.0);
    double lerp(double a, double b) => a + (b - a) * k;
    return Container(
      padding: EdgeInsets.fromLTRB(16, lerp(12, 6), 16, lerp(8, 6)),
      decoration: BoxDecoration(color: pal.panel, border: Border(bottom: BorderSide(color: pal.line.withValues(alpha: k)))),
      alignment: Alignment.topCenter,
      child: form(lerp(46, 38)),
    );
  }

  @override
  bool shouldRebuild(_StickyForm old) => true; // поле зависит от текста и фокуса — перестраиваем вместе с окном
}

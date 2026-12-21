// «Путеводитель» и «Симфония» — как в веб-версии (TopicsSheet.jsx, SymphonySheet.jsx) и в Swift (GuideViews.swift).
// Данные — файлами на сайте (guide/, symphony/), читаются по мере надобности. Нажатие на ссылку или текст стиха
// открывает место в читалке.
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/books.dart';
import '../../core/i18n.dart';
import '../../core/net.dart' show download;
import '../../core/panes.dart';
import '../../core/settings.dart';
import '../../ui/kit.dart';
import '../bookmarks/marks.dart' show verseText;
import '../hub.dart' show Hub;
import '../shell/sheet.dart' show SwitchField;
import 'sheet.dart';

final _cache = <String, Future<dynamic>>{};

/// Сохранённое на телефоне: всё, что уже открывали, и скачанное целиком («Скачать для работы без сети»)
Future<Directory> _dir() async => Directory('${(await getApplicationSupportDirectory()).path}/GuideCache');

Future<File> _file(String path) async => File('${(await _dir()).path}/$path');

Future<void> _save(String path, List<int> bytes) async {
  final f = await _file(path);
  await f.parent.create(recursive: true);
  await f.writeAsBytes(bytes, flush: true);
}

Future<bool> _complete(String pack) async => (await _file('$pack/.complete')).exists();

/// Сначала сохранённое (свежее месяца или скачанное целиком), иначе с сайта; без связи — сохранённое любой давности
Future<dynamic> _json(String path) => _cache[path] ??= () async {
      final f = await _file(path);
      final has = await f.exists();
      if (has) {
        final fresh = DateTime.now().difference(await f.lastModified()).inDays < 30 || await _complete(path.split('/').first);
        if (fresh) {
          try {
            return jsonDecode(await f.readAsString());
          } catch (_) {}
        }
      }
      try {
        final bytes = await download(Uri.encodeFull(path));
        final v = jsonDecode(utf8.decode(bytes));
        await _save(path, bytes);
        return v;
      } catch (_) {
        if (has) {
          try {
            return jsonDecode(await f.readAsString());
          } catch (_) {}
        }
        _cache.remove(path); // без связи — попробуем в следующий раз
        rethrow;
      }
    }();

/// Весь раздел на телефон: Путеводитель — тремя файлами (темы и книги общими), Симфония — список слов и буквы
Future<void> _downloadPack(String pack, void Function(double) progress) async {
  if (pack == 'guide') {
    await _save('guide/index.json', await download('guide/index.json'));
    progress(0.1);
    var k = 0;
    for (final (bundle, sub) in const [('guide/all-t.json', 't'), ('guide/all-book.json', 'book')]) {
      final all = jsonDecode(utf8.decode(await download(bundle))) as Map<String, dynamic>;
      for (final e in all.entries) {
        await _save('guide/$sub/${e.key}.json', utf8.encode(jsonEncode(e.value)));
      }
      progress(++k == 1 ? 0.6 : 1);
    }
  } else {
    await _save('symphony/index.json', await download('symphony/index.json'));
    final words = await download('symphony/words.json');
    await _save('symphony/words.json', words);
    final letters = <String>[];
    for (final e in jsonDecode(utf8.decode(words)) as List) {
      final l = _SymphonySheetState._letterOf(e[0] as String);
      if (!letters.contains(l)) letters.add(l);
    }
    for (var i = 0; i < letters.length; i++) {
      await _save('symphony/w/${letters[i]}.json', await download(Uri.encodeFull('symphony/w/${letters[i]}.json')));
      progress((i + 1) / letters.length);
    }
  }
  await _save('$pack/.complete', const []);
}

/// Кнопка в шапке: скачать раздел для работы без сети, скачано — удалить с телефона
class _OfflineButton extends ConsumerStatefulWidget {
  const _OfflineButton(this.pack, this.size);
  final String pack, size;
  @override
  ConsumerState<_OfflineButton> createState() => _OfflineButtonState();
}

class _OfflineButtonState extends ConsumerState<_OfflineButton> {
  bool _done = false;
  double? _p;

  @override
  void initState() {
    super.initState();
    _complete(widget.pack).then((v) => mounted ? setState(() => _done = v) : null);
  }

  Future<void> _run() async {
    setState(() => _p = 0);
    try {
      await _downloadPack(widget.pack, (v) => mounted ? setState(() => _p = v) : null);
      _done = true;
      Hub.toast(t('Скачано — работает без сети'));
    } catch (_) {
      Hub.toast(t('Не удалось скачать. Проверьте связь.'));
    }
    if (mounted) setState(() => _p = null);
  }

  Future<void> _remove() async {
    try {
      await Directory('${(await _dir()).path}/${widget.pack}').delete(recursive: true);
    } catch (_) {}
    _cache.removeWhere((k, _) => k.startsWith('${widget.pack}/'));
    if (mounted) setState(() => _done = false);
  }

  @override
  Widget build(BuildContext context) {
    final pal = ref.watch(settingsProvider.select((s) => s.palette));
    if (_p != null) return Padding(padding: const EdgeInsets.all(10), child: SizedBox(width: 22, height: 22, child: CircularProgressIndicator(value: _p, strokeWidth: 2.5, color: pal.accent)));
    return PopupMenuButton<String>(
      tooltip: t('Без сети'),
      color: pal.panel,
      icon: Icon(_done ? LucideIcons.cloudCheck : LucideIcons.cloudDownload, color: _done ? pal.accent : pal.muted, size: 22),
      onSelected: (v) => v == 'get' ? _run() : _remove(),
      itemBuilder: (_) => [
        if (_done) ...[
          PopupMenuItem(enabled: false, child: Text(t('Скачано — работает без сети'), style: TextStyle(color: pal.muted))),
          PopupMenuItem(value: 'del', child: Text(t('Удалить с телефона'), style: TextStyle(color: pal.text))),
        ] else
          PopupMenuItem(value: 'get', child: Text('${t('Скачать для работы без сети')} (${widget.size})', style: TextStyle(color: pal.text))),
      ],
    );
  }
}

/// Темы «Путеводителя», где есть стих: (номер темы, название, сколько мест в теме) — сначала узкие
Future<List<(String, String, int?)>> verseTopics(VerseRef at) async {
  try {
    final ix = (await _json('guide/index.json')) as Map<String, dynamic>;
    if (!(ix['books'] as Map).containsKey(at.book)) return const [];
    final b = (await _json('guide/book/${at.book}.json')) as Map<String, dynamic>;
    final topics = (ix['topics'] as Map).cast<String, dynamic>();
    final seen = <String>{};
    final out = <(String, String, int?)>[];
    for (final x in (b['${at.chapter}'] as List?) ?? const []) {
      final id = x['t'] as String;
      final r = (x['r'] as String).split('-');
      final a = r.first.split('.');
      final v0 = a.length > 2 ? int.tryParse(a[2]) ?? 1 : 1;
      var v1 = v0;
      if (r.length > 1) {
        final e = r[1].split('.');
        final ec = e.length >= 3 ? int.tryParse(e[1]) : at.chapter;
        v1 = (ec ?? at.chapter) > at.chapter ? 9999 : int.tryParse(e.last) ?? v0;
      }
      if (!topics.containsKey(id) || at.verse < v0 || at.verse > v1 || !seen.add(id)) continue;
      out.add((id, _said(topics[id]['ru'], topics[id]['en']), (topics[id]['n'] as num?)?.toInt()));
    }
    out.sort((a, b) => (a.$3 ?? 0) - (b.$3 ?? 0));
    return out;
  } catch (_) {
    return const [];
  }
}

Future<void> openGuideTopic(BuildContext context, String id) => showSheet(context, GuideSheet(topic: id), size: SheetSize.tall);
Future<void> openSymphonyWord(BuildContext context, String word) => showSheet(context, SymphonySheet(word: word), size: SheetSize.tall);

/// Подпись на языке интерфейса: русская — для русского, украинского и белорусского, иначе английская
String _said(dynamic ru, dynamic en) {
  final v = const ['ru', 'uk', 'be'].contains(currentLang) ? ru : en;
  return (v ?? ru ?? en ?? '') as String;
}

String _fold(String s) => s.toLowerCase().replaceAll('ё', 'е');

/// «John.3.16» или «John.3.16-John.3.18»: начало и подпись «Ин 3:16–18»
(VerseRef, String)? _osis(String s) {
  final parts = s.split('-');
  final a = parts.first.split('.');
  if (a.length < 2) return null;
  final c = int.tryParse(a[1]), v = a.length > 2 ? int.tryParse(a[2]) : 1;
  if (c == null || v == null) return null;
  var label = '${Books.instance.meta(a[0]).short} $c:$v';
  if (parts.length > 1) {
    final b = parts[1].split('.');
    final ec = b.length >= 3 ? int.tryParse(b[1]) : b.length == 2 ? int.tryParse(b[0]) : c;
    final ev = int.tryParse(b.last);
    if (ec != null && ev != null) label += ec != c ? '–$ec:$ev' : (ev != v ? '–$ev' : '');
  }
  return (VerseRef(a[0], c, v), label);
}

int _bookOrder(String book) => Books.instance.meta(book).order;

void _openRef(BuildContext context, WidgetRef ref, VerseRef r) {
  ref.read(panesProvider.notifier).navigate(0, r);
  closeAllSheets(context);
}

Future<void> openGuide(BuildContext context, WidgetRef ref, int pane) => showSheet(context, const GuideSheet(), size: SheetSize.tall);
Future<void> openSymphony(BuildContext context, WidgetRef ref, int pane) => showSheet(context, const SymphonySheet(), size: SheetSize.tall);

// ---- общие кусочки ----

class _Refs extends ConsumerWidget {
  const _Refs(this.refs, {this.moduleId});
  final List<String> refs;
  final String? moduleId; // задан — под каждой ссылкой текст стиха

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = ref.watch(settingsProvider.select((s) => s.palette));
    final list = [for (final r in refs) ?_osis(r)];
    Widget chip((VerseRef, String) x) => Material(
          color: pal.accent.withValues(alpha: 0.1),
          shape: const StadiumBorder(),
          child: InkWell(
            customBorder: const StadiumBorder(),
            onTap: () => _openRef(context, ref, x.$1),
            child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5), child: Text(x.$2, style: TextStyle(color: pal.accent, fontSize: 14, fontWeight: FontWeight.w600))),
          ),
        );
    if (moduleId == null) return Wrap(spacing: 6, runSpacing: 6, children: [for (final x in list) chip(x)]);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final x in list) ...[
        chip(x),
        if (verseText(moduleId!, x.$1) case final t?)
          GestureDetector(
            onTap: () => _openRef(context, ref, x.$1),
            child: Padding(padding: const EdgeInsets.only(top: 4, bottom: 8), child: Text(t, style: TextStyle(color: pal.text, fontSize: 15, height: 1.4))),
          ),
      ],
    ]);
  }
}

Widget _countRow(Palette pal, String title, int? n, VoidCallback onTap) => InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: pal.line))),
        child: Row(children: [
          Expanded(child: Text(title, style: TextStyle(color: pal.text, fontSize: 16))),
          if (n != null) Text('$n', style: TextStyle(color: pal.muted, fontSize: 14, fontFeatures: const [FontFeature.tabularFigures()])),
          const SizedBox(width: 6),
          Icon(Icons.chevron_right_rounded, size: 20, color: pal.muted),
        ]),
      ),
    );

Widget _header(Palette pal, String text) => Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 4),
      child: Text(text, style: TextStyle(color: pal.muted, fontSize: 14, fontWeight: FontWeight.w600)),
    );

Widget _search(Palette pal, String hint, ValueChanged<String> onChanged) => TextField(
      onChanged: onChanged,
      style: TextStyle(color: pal.text, fontSize: 16),
      decoration: InputDecoration(
        isDense: true,
        hintText: hint,
        hintStyle: TextStyle(color: pal.muted),
        prefixIcon: Icon(Icons.search_rounded, color: pal.muted),
        filled: true,
        fillColor: tint(pal.text, pal.panel, 0.06),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
      ),
    );

Widget _list(List<Widget Function()> rows) {
  return Builder(builder: (context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    return ListView.builder(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 20 + bottom),
      itemCount: rows.length,
      itemBuilder: (_, i) => rows[i](),
    );
  });
}

Widget _failedText(Palette pal, String text) => Padding(padding: const EdgeInsets.all(24), child: Text(text, style: TextStyle(color: pal.muted, fontSize: 15)));

/// Выпадающий выбор (как «Книга» в теме)
Widget _menu(Palette pal, String label, String value, List<(String, String)> options, ValueChanged<String> onChanged) => DropdownButtonFormField<String>(
      initialValue: value,
      isExpanded: true,
      dropdownColor: pal.panel,
      style: TextStyle(color: pal.text, fontSize: 15),
      decoration: InputDecoration(
        isDense: true,
        labelText: label,
        filled: true,
        fillColor: tint(pal.text, pal.panel, 0.06),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
      ),
      items: [for (final o in options) DropdownMenuItem(value: o.$1, child: Text(o.$2))],
      onChanged: (v) => v == null ? null : onChanged(v),
    );

const _loading = Padding(padding: EdgeInsets.symmetric(vertical: 40), child: Center(child: Spinner(size: 24)));

// ---- Путеводитель ----

class GuideSheet extends ConsumerStatefulWidget {
  const GuideSheet({super.key, this.topic});
  final String? topic; // открыть сразу тему (из «Всё о стихе»)
  @override
  ConsumerState<GuideSheet> createState() => _GuideSheetState();
}

class _GuideSheetState extends ConsumerState<GuideSheet> {
  Map<String, dynamic>? _ix;
  bool _failed = false;
  String _tab = 'sections';
  String _q = '';
  List<(String, String, String)> _names = []; // id, название, для поиска — по алфавиту
  // экран темы или книги; null — главный
  final _stack = <(String, String, int?)>[]; // ('topic', id, null) / ('book', книга, глава)
  Map<String, dynamic>? _data; // тема или книга на экране
  bool _dataFailed = false;
  String _order = 'sense', _part = 'all', _book = '';
  bool _texts = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final ix = (await _json('guide/index.json')) as Map<String, dynamic>;
      final topics = (ix['topics'] as Map).cast<String, dynamic>();
      _names = [for (final e in topics.entries) (e.key, _said(e.value['ru'], e.value['en']), _fold(_said(e.value['ru'], e.value['en'])))]..sort((a, b) => a.$2.compareTo(b.$2));
      if (!mounted) return;
      setState(() => _ix = ix);
      if (widget.topic != null && _stack.isEmpty) _show(('topic', widget.topic!, null));
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  String _name(String id) {
    final t = _ix?['topics']?[id];
    return t == null ? id : _said(t['ru'], t['en']);
  }

  void _show((String, String, int?) v) {
    setState(() {
      _stack.add(v);
      _data = null;
      _dataFailed = false;
      _book = '';
      _part = 'all';
    });
    _loadData();
  }

  void _back() {
    setState(() {
      _stack.removeLast();
      _data = null;
      _book = '';
      _part = 'all';
    });
    if (_stack.isNotEmpty) _loadData();
  }

  Future<void> _loadData() async {
    final v = _stack.last;
    try {
      final d = (await _json(v.$1 == 'topic' ? 'guide/t/${v.$2}.json' : 'guide/book/${v.$2}.json')) as Map<String, dynamic>;
      if (mounted && _stack.isNotEmpty && _stack.last == v) setState(() => _data = d);
    } catch (_) {
      if (mounted) setState(() => _dataFailed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = ref.watch(settingsProvider.select((s) => s.palette));
    final ix = _ix;
    final failText = t('Не удалось загрузить путеводитель. Проверьте связь.');
    Widget body;
    var title = t('Путеводитель');
    if (_failed) {
      body = _failedText(pal, failText);
    } else if (ix == null) {
      body = _loading;
    } else if (_stack.isEmpty) {
      body = _home(pal, ix);
    } else {
      final v = _stack.last;
      title = v.$1 == 'topic' ? _name(v.$2) : Books.instance.meta(v.$2).name;
      body = _dataFailed ? _failedText(pal, failText) : _data == null ? _loading : v.$1 == 'topic' ? _topic(pal, _data!) : _bookView(pal, _data!, v.$3);
    }
    return SheetScaffold(title: title, onBack: _stack.isEmpty ? null : _back, headerExtra: const [_OfflineButton('guide', '≈ 22 МБ')], body: body);
  }


  Widget _topicRow(Palette pal, String id) => _countRow(pal, _name(id), (_ix!['topics'][id]?['n'] as num?)?.toInt(), () => _show(('topic', id, null)));

  Widget _home(Palette pal, Map<String, dynamic> ix) {
    final topics = (ix['topics'] as Map).cast<String, dynamic>();
    final rows = <Widget Function()>[() => _search(pal, t('Найти тему'), (v) => setState(() => _q = v))];
    final q = _fold(_q.trim());
    if (q.isNotEmpty) {
      final found = [..._names.where((x) => x.$3.startsWith(q)), ..._names.where((x) => !x.$3.startsWith(q) && x.$3.contains(q))];
      if (found.isEmpty) rows.add(() => _failedText(pal, t('Нет такой темы')));
      for (final x in found.take(400)) {
        rows.add(() => _topicRow(pal, x.$1));
      }
      return _list(rows);
    }
    rows.add(() => Padding(
          padding: const EdgeInsets.only(top: 12),
          child: _menu(pal, t('Показать'), _tab, [('sections', t('Разделы')), ('books', t('По книгам')), ('abc', t('По алфавиту'))], (v) => setState(() => _tab = v)),
        ));
    if (_tab == 'books') {
      final books = (ix['books'] as Map).cast<String, dynamic>();
      for (final (tm, name) in [('OT', t('Ветхий Завет')), ('NT', t('Новый Завет'))]) {
        rows.add(() => _header(pal, name));
        final ids = books.keys.where((b) => Books.instance.meta(b).testament == tm).toList()..sort((a, b) => _bookOrder(a) - _bookOrder(b));
        for (final b in ids) {
          rows.add(() => _countRow(pal, Books.instance.meta(b).name, (books[b] as num).toInt(), () => _show(('book', b, null))));
        }
      }
    } else if (_tab == 'abc') {
      for (final x in _names) {
        rows.add(() => _topicRow(pal, x.$1));
      }
    } else {
      for (final s in ix['sections'] as List) {
        rows.add(() => _header(pal, _said(s['ru'], s['en'])));
        for (final id in (s['topics'] as List).cast<String>()) {
          if (topics.containsKey(id)) rows.add(() => _topicRow(pal, id));
        }
      }
    }
    return _list(rows);
  }

  bool _inPart(String b) => _part == 'all' || Books.instance.meta(b).testament == _part;
  bool _ok(String r) {
    final b = r.split('.').first;
    return _book.isEmpty ? _inPart(b) : b == _book;
  }

  Widget _topic(Palette pal, Map<String, dynamic> d) {
    final parts = d['parts'] as List;
    final seen = <String>{};
    final counts = <String, int>{};
    for (final p in parts) {
      for (final x in p['items'] as List) {
        for (final r in [...(x['r'] as List), ...((x['f'] as List?) ?? const [])].cast<String>()) {
          final b = r.split('.').first;
          if (seen.add(r) && _inPart(b)) counts[b] = (counts[b] ?? 0) + 1;
        }
      }
    }
    final books = counts.keys.toList()..sort((a, b) => _bookOrder(a) - _bookOrder(b));
    final mod = _texts ? ref.read(panesProvider).first.moduleId : null;
    final rows = <Widget Function()>[
      () => Segmented<String>(options: [('sense', t('По смыслу')), ('books', t('По книгам'))], value: _order, onChanged: (v) => setState(() => _order = v)),
      () => Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Segmented<String>(
              options: [('all', t('Вся Библия')), ('OT', t('Ветхий Завет')), ('NT', t('Новый Завет'))],
              value: _part,
              onChanged: (v) => setState(() {
                _part = v;
                _book = '';
              }),
            ),
          ),
      if (books.length > 1) () => _bookPick(pal, books, counts),
      () => SwitchField(label: t('Тексты стихов'), value: _texts, onChanged: (v) => setState(() => _texts = v)),
    ];
    if (_order == 'books') {
      final all = <String, (VerseRef, List<String>)>{};
      for (final p in parts) {
        for (final x in p['items'] as List) {
          final name = _said(x['ru'], x['en']);
          for (final r in [...(x['r'] as List), ...((x['f'] as List?) ?? const [])].cast<String>()) {
            if (!_ok(r)) continue;
            final o = _osis(r);
            if (o == null) continue;
            final e = all[r] ??= (o.$1, <String>[]);
            if (name.isNotEmpty && !e.$2.contains(name)) e.$2.add(name);
          }
        }
      }
      final sorted = all.entries.toList()
        ..sort((a, b) {
          final x = a.value.$1, y = b.value.$1;
          return _bookOrder(x.book) != _bookOrder(y.book) ? _bookOrder(x.book) - _bookOrder(y.book) : x.chapter != y.chapter ? x.chapter - y.chapter : x.verse - y.verse;
        });
      String? book;
      for (final e in sorted) {
        final b = e.value.$1.book;
        if (b != book) {
          book = b;
          final n = sorted.where((s) => s.value.$1.book == b).length;
          rows.add(() => _header(pal, '${Books.instance.meta(b).name}  $n'));
        }
        rows.add(() => Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _Refs([e.key], moduleId: mod),
                if (e.value.$2.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 3), child: Text(e.value.$2.join(', '), style: TextStyle(color: pal.muted, fontSize: 14))),
              ]),
            ));
      }
    } else {
      for (final p in parts) {
        final items = [
          for (final x in p['items'] as List)
            if ([...(x['r'] as List), ...((x['f'] as List?) ?? const [])].cast<String>().any(_ok)) x,
        ];
        if (items.isEmpty) continue;
        if (p['ru'] != null) rows.add(() => _header(pal, _said(p['ru'], p['en'])));
        String? group;
        for (final x in items) {
          final g = x['g'] is List && (x['g'] as List).isNotEmpty ? _said((x['g'] as List)[0], (x['g'] as List).length > 1 ? (x['g'] as List)[1] : null) : null;
          final head = g != group ? g : null;
          group = g;
          final r = (x['r'] as List).cast<String>().where(_ok).toList();
          final f = ((x['f'] as List?) ?? const []).cast<String>().where(_ok).toList();
          final title = _said(x['ru'], x['en']);
          rows.add(() => Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  if (head != null) Padding(padding: const EdgeInsets.only(bottom: 4), child: Text(head, style: TextStyle(color: pal.muted, fontSize: 13, fontWeight: FontWeight.w600))),
                  if (title.isNotEmpty) Padding(padding: const EdgeInsets.only(bottom: 5), child: Text(title, style: TextStyle(color: pal.text, fontSize: 15.5, height: 1.35))),
                  if (r.isNotEmpty) _Refs(r, moduleId: mod),
                  if (f.isNotEmpty) ...[
                    Padding(padding: const EdgeInsets.only(top: 6, bottom: 4), child: Text(t('Исполнение'), style: TextStyle(color: pal.muted, fontSize: 13))),
                    _Refs(f, moduleId: mod),
                  ],
                ]),
              ));
        }
      }
    }
    return _list(rows);
  }

  Widget _bookPick(Palette pal, List<String> books, Map<String, int> counts) => Padding(
        padding: const EdgeInsets.only(top: 10),
        child: DropdownButtonFormField<String>(
          initialValue: _book,
          isExpanded: true,
          dropdownColor: pal.panel,
          style: TextStyle(color: pal.text, fontSize: 15),
          decoration: InputDecoration(
            isDense: true,
            labelText: t('Книга'),
            filled: true,
            fillColor: tint(pal.text, pal.panel, 0.06),
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          ),
          items: [
            DropdownMenuItem(value: '', child: Text('${t('Все книги')} (${counts.values.fold<int>(0, (a, b) => a + b)})')),
            for (final b in books) DropdownMenuItem(value: b, child: Text('${Books.instance.meta(b).name} (${counts[b]})')),
          ],
          onChanged: (v) => setState(() => _book = v ?? ''),
        ),
      );

  Widget _bookView(Palette pal, Map<String, dynamic> d, int? chapter) {
    final topics = (_ix!['topics'] as Map).cast<String, dynamic>();
    final chapters = d.keys.map(int.tryParse).whereType<int>().toList()..sort();
    final rows = <Widget Function()>[];
    final at = <int, int>{}; // глава → номер строки (для перехода по главам)
    rows.add(() => Wrap(spacing: 6, runSpacing: 6, children: [
          for (final c in chapters)
            Material(
              color: pal.accent.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                borderRadius: BorderRadius.circular(10),
                onTap: () => _jump(at[c] ?? 0),
                child: SizedBox(width: 40, height: 34, child: Center(child: Text('$c', style: TextStyle(color: pal.accent, fontSize: 14.5, fontWeight: FontWeight.w600)))),
              ),
            ),
        ]));
    for (final c in chapters) {
      at[c] = rows.length;
      rows.add(() => _header(pal, t('Глава {n}', {'n': '$c'})));
      final byTopic = <String, List>{};
      for (final x in d['$c'] as List) {
        if (topics.containsKey(x['t'])) (byTopic[x['t'] as String] ??= []).add(x);
      }
      for (final e in byTopic.entries) {
        rows.add(() => Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                InkWell(
                  onTap: () => _show(('topic', e.key, null)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Flexible(child: Text(_name(e.key), style: TextStyle(color: pal.text, fontSize: 15.5, fontWeight: FontWeight.w600))),
                    Icon(Icons.chevron_right_rounded, size: 18, color: pal.muted),
                  ]),
                ),
                for (final x in e.value) ...[
                  const SizedBox(height: 5),
                  _Refs([x['r'] as String]),
                  if (_said(x['ru'], x['en']).isNotEmpty) Padding(padding: const EdgeInsets.only(top: 3), child: Text(_said(x['ru'], x['en']), style: TextStyle(color: pal.muted, fontSize: 14))),
                ],
              ]),
            ));
      }
    }
    _rowCount = rows.length;
    if (chapter != null && at[chapter] != null && !_jumped) {
      _jumped = true;
      WidgetsBinding.instance.addPostFrameCallback((_) => _jump(at[chapter]!));
    }
    return _ListJump(rows: rows, controller: _scroll);
  }

  final _scroll = ScrollController();
  int _rowCount = 0;
  bool _jumped = false;

  /// Переход к строке: строки разной высоты — прокручиваем по долям, пока строка не окажется сверху
  void _jump(int row) {
    if (!_scroll.hasClients || _rowCount == 0) return;
    final max = _scroll.position.maxScrollExtent;
    _scroll.jumpTo((max * row / _rowCount).clamp(0, max));
    WidgetsBinding.instance.addPostFrameCallback((_) => _keys[row]?.currentContext == null ? null : Scrollable.ensureVisible(_keys[row]!.currentContext!, duration: const Duration(milliseconds: 200)));
  }

  final _keys = <int, GlobalKey>{};

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }
}

/// Список книги с переходом по главам: у строк — ключи, чтобы докрутить точно
class _ListJump extends StatelessWidget {
  const _ListJump({required this.rows, required this.controller});
  final List<Widget Function()> rows;
  final ScrollController controller;
  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).padding.bottom;
    final state = context.findAncestorStateOfType<_GuideSheetState>();
    return ListView.builder(
      controller: controller,
      padding: EdgeInsets.fromLTRB(16, 12, 16, 20 + bottom),
      itemCount: rows.length,
      itemBuilder: (_, i) => KeyedSubtree(key: state?._keys.putIfAbsent(i, GlobalKey.new), child: rows[i]()),
    );
  }
}

// ---- Симфония ----

class SymphonySheet extends ConsumerStatefulWidget {
  const SymphonySheet({super.key, this.word});
  final String? word; // открыть сразу слово (из окна слова)
  @override
  ConsumerState<SymphonySheet> createState() => _SymphonySheetState();
}

class _SymphonySheetState extends ConsumerState<SymphonySheet> {
  List<(String, int)>? _words;
  List<String> _folded = [];
  final _byLetter = <String, List<(String, int)>>{};
  final _letters = <String>[];
  bool _failed = false;
  String _letter = 'А';
  String _q = '';
  int _limit = 300;
  // слово на экране
  String? _word;
  Map<String, dynamic>? _letterData;
  List? _books; // symphony/index.json → books
  String _part = 'all', _book = '';
  int _shown = 40;

  static String _letterOf(String w) {
    final l = w.substring(0, 1).toUpperCase();
    return l == 'Ё' ? 'Е' : l;
  }

  @override
  void initState() {
    super.initState();
    _load();
    if (widget.word != null) _open(widget.word!);
  }

  Future<void> _load() async {
    try {
      final w = [for (final e in (await _json('symphony/words.json')) as List) (e[0] as String, (e[1] as num).toInt())];
      for (final x in w) {
        final l = _letterOf(x.$1);
        if (!_byLetter.containsKey(l)) _letters.add(l);
        (_byLetter[l] ??= []).add(x);
      }
      _folded = [for (final x in w) _fold(x.$1)];
      if (mounted) setState(() => _words = w);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  Future<void> _open(String word) async {
    setState(() {
      _word = word;
      _book = '';
      _shown = 40;
      _letterData = null;
    });
    try {
      _books ??= ((await _json('symphony/index.json')) as Map)['books'] as List;
      final d = (await _json('symphony/w/${_letterOf(word)}.json')) as Map<String, dynamic>;
      if (mounted && _word == word) setState(() => _letterData = d);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  /// Все стихи слова: номера в файле — разностями
  List<VerseRef> _refs(Map e) {
    final starts = <(int, String, int)>[];
    var n = 0;
    for (final b in _books!) {
      final counts = (b[1] as List).cast<num>();
      for (var c = 0; c < counts.length; c++) {
        starts.add((n, b[0] as String, c + 1));
        n += counts[c].toInt();
      }
    }
    final out = <VerseRef>[];
    var sum = 0;
    for (final d in (e['v'] as List).cast<num>()) {
      sum += d.toInt();
      var lo = 0, hi = starts.length - 1;
      while (lo < hi) {
        final mid = (lo + hi + 1) >> 1;
        if (starts[mid].$1 <= sum) {
          lo = mid;
        } else {
          hi = mid - 1;
        }
      }
      final s = starts[lo];
      out.add(VerseRef(s.$2, s.$3, sum - s.$1 + 1));
    }
    return out;
  }

  static List<int> _ids(dynamic l) => l == null ? const [] : l is List ? l.cast<num>().map((x) => x.toInt()).toList() : [(l as num).toInt()];

  @override
  Widget build(BuildContext context) {
    final pal = ref.watch(settingsProvider.select((s) => s.palette));
    final failText = t('Не удалось загрузить Симфонию. Проверьте связь.');
    Widget body;
    if (_failed) {
      body = _failedText(pal, failText);
    } else if (_word != null) {
      body = _letterData == null ? _loading : _wordView(pal, _word!, _letterData!);
    } else if (_words == null) {
      body = _loading;
    } else {
      body = _home(pal);
    }
    return SheetScaffold(
      title: _word ?? t('Симфония'),
      onBack: _word == null ? null : () => setState(() => _word = null),
      headerExtra: const [_OfflineButton('symphony', '≈ 5 МБ')],
      body: body,
    );
  }


  Widget _row(Palette pal, (String, int) w) => _countRow(pal, w.$1, w.$2, () => _open(w.$1));

  final _scroll = ScrollController();

  /// Поиск, лента букв и лента слогов — всегда на виду сверху; под ними — слова буквы по слогам или найденные
  Widget _home(Palette pal) {
    final q = _fold(_q.trim());
    final rows = <Widget Function()>[];
    final at = <String, int>{};
    var groups = <(String, List<(String, int)>)>[];
    if (q.isNotEmpty) {
      final all = _words!;
      final found = <(String, int)>[];
      for (var i = 0; i < all.length; i++) {
        if (_folded[i].startsWith(q)) found.add(all[i]);
      }
      for (var i = 0; i < all.length; i++) {
        if (!_folded[i].startsWith(q) && _folded[i].contains(q)) found.add(all[i]);
      }
      if (found.isEmpty) rows.add(() => _failedText(pal, t('Нет такого слова')));
      for (final w in found.take(_limit)) {
        rows.add(() => _row(pal, w));
      }
      if (found.length > _limit) rows.add(() => TextButton(onPressed: () => setState(() => _limit += 600), child: Text('${t('Показать ещё')} (${found.length - _limit})')));
    } else {
      // слова буквы — группами по первым двум буквам («На», «Не», «Ни»…)
      for (final w in _byLetter[_letter] ?? const <(String, int)>[]) {
        final s = _fold(w.$1);
        final key = s.substring(0, 1).toUpperCase() + (s.length > 1 ? s.substring(1, 2) : '');
        if (groups.isEmpty || groups.last.$1 != key) groups.add((key, []));
        groups.last.$2.add(w);
      }
      for (final g in groups) {
        at[g.$1] = rows.length;
        rows.add(() => _header(pal, '${g.$1}  ${g.$2.length}'));
        for (final w in g.$2) {
          rows.add(() => _row(pal, w));
        }
      }
    }
    _total = math.max(1, rows.length);
    void jump(String key) {
      final i = at[key];
      if (i == null || !_scroll.hasClients) return;
      final c = _keys[i]?.currentContext;
      if (c != null) {
        Scrollable.ensureVisible(c, duration: const Duration(milliseconds: 250));
        return;
      }
      _scroll.jumpTo((_scroll.position.maxScrollExtent * i / _total).clamp(0, _scroll.position.maxScrollExtent));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final c2 = _keys[i]?.currentContext;
        if (c2 != null) Scrollable.ensureVisible(c2);
      });
    }

    Widget strip(double h, List<Widget> items) => SizedBox(
          height: h,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 6),
            itemBuilder: (_, i) => items[i],
          ),
        );
    final bottom = MediaQuery.of(context).padding.bottom;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: _search(pal, t('Найти слово'), (v) => setState(() {
              _q = v;
              _limit = 300;
            })),
      ),
      if (q.isEmpty) ...[
        strip(40, [
          for (final l in _letters)
            Material(
              color: l == _letter ? pal.accent : tint(pal.text, pal.panel, 0.07),
              borderRadius: BorderRadius.circular(12),
              child: InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => setState(() {
                  _letter = l;
                  if (_scroll.hasClients) _scroll.jumpTo(0);
                }),
                child: SizedBox(width: 40, child: Center(child: Text(l, style: TextStyle(color: l == _letter ? pal.onAccent : pal.text, fontSize: 16, fontWeight: FontWeight.w600)))),
              ),
            ),
        ]),
        if (groups.length > 1) ...[
          const SizedBox(height: 8),
          strip(32, [
            for (final g in groups)
              Material(
                color: pal.accent.withValues(alpha: 0.12),
                shape: const StadiumBorder(),
                child: InkWell(
                  customBorder: const StadiumBorder(),
                  onTap: () => jump(g.$1),
                  child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Center(child: Text(g.$1, style: TextStyle(color: pal.accent, fontSize: 14, fontWeight: FontWeight.w600)))),
                ),
              ),
          ]),
        ],
        const SizedBox(height: 4),
      ],
      Expanded(
        child: ListView.builder(
          controller: _scroll,
          padding: EdgeInsets.fromLTRB(16, 0, 16, 20 + bottom),
          itemCount: rows.length,
          itemBuilder: (_, i) => at.containsValue(i) ? KeyedSubtree(key: _keys.putIfAbsent(i, GlobalKey.new), child: rows[i]()) : rows[i](),
        ),
      ),
    ]);
  }

  int _total = 1;
  final _keys = <int, GlobalKey>{};

  Widget _wordView(Palette pal, String word, Map<String, dynamic> letter) {
    final e = letter[word] as Map?;
    if (e == null) return _failedText(pal, t('Нет такого слова'));
    const mod = 'rst-plus';
    final forms = {for (final f in ((e['f'] as List?) ?? const []).cast<String>()) f.toLowerCase()};
    final ids = _ids(e['l']);
    final family = ids.isEmpty ? [word] : (letter.keys.where((k) => _ids(letter[k]['l']).any(ids.contains)).toList()..sort());
    final inPart = _refs(e).where((r) => _part == 'all' || Books.instance.meta(r.book).testament == _part).toList();
    final counts = <String, int>{};
    for (final r in inPart) {
      counts[r.book] = (counts[r.book] ?? 0) + 1;
    }
    final books = counts.keys.toList()..sort((a, b) => _bookOrder(a) - _bookOrder(b));
    final list = _book.isEmpty ? inPart : inPart.where((r) => r.book == _book).toList();
    final rows = <Widget Function()>[
      if (family.length > 1)
        () => Wrap(spacing: 6, runSpacing: 6, children: [
              for (final n in family)
                Material(
                  color: n == word ? pal.accent : tint(pal.text, pal.panel, 0.07),
                  shape: const StadiumBorder(),
                  child: InkWell(
                    customBorder: const StadiumBorder(),
                    onTap: n == word ? null : () => _open(n),
                    child: Padding(padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6), child: Text(n, style: TextStyle(color: n == word ? pal.onAccent : pal.text, fontSize: 14, fontWeight: FontWeight.w600))),
                  ),
                ),
            ]),
      () => Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Segmented<String>(
              options: [('all', t('Вся Библия')), ('OT', t('Ветхий Завет')), ('NT', t('Новый Завет'))],
              value: _part,
              onChanged: (v) => setState(() {
                _part = v;
                _book = '';
                _shown = 40;
              }),
            ),
          ),
      if (books.length > 1)
        () => Padding(
              padding: const EdgeInsets.only(top: 10),
              child: DropdownButtonFormField<String>(
                initialValue: _book,
                isExpanded: true,
                dropdownColor: pal.panel,
                style: TextStyle(color: pal.text, fontSize: 15),
                decoration: InputDecoration(
                  isDense: true,
                  labelText: t('Книга'),
                  filled: true,
                  fillColor: tint(pal.text, pal.panel, 0.06),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
                items: [
                  DropdownMenuItem(value: '', child: Text('${t('Все книги')} (${inPart.length})')),
                  for (final b in books) DropdownMenuItem(value: b, child: Text('${Books.instance.meta(b).name} (${counts[b]})')),
                ],
                onChanged: (v) => setState(() {
                  _book = v ?? '';
                  _shown = 40;
                }),
              ),
            ),
    ];
    String? group;
    for (final r in list.take(_shown)) {
      if (r.book != group) {
        group = r.book;
        rows.add(() => _header(pal, '${Books.instance.meta(r.book).name}  ${counts[r.book]}'));
      }
      rows.add(() => InkWell(
            onTap: () => _openRef(context, ref, r),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(Books.instance.formatRef(r.book, r.chapter, r.verse), style: TextStyle(color: pal.accent, fontSize: 14, fontWeight: FontWeight.w600)),
                const SizedBox(height: 3),
                Text.rich(_marked(verseText(mod, r) ?? '', forms, pal), style: TextStyle(color: pal.text, fontSize: 15, height: 1.4)),
              ]),
            ),
          ));
    }
    if (list.length > _shown) rows.add(() => TextButton(onPressed: () => setState(() => _shown += 80), child: Text('${t('Показать ещё')} (${list.length - _shown})')));
    rows.add(() => Padding(padding: const EdgeInsets.only(top: 12), child: Text(t('Синодальный перевод (RST+)'), style: TextStyle(color: pal.muted, fontSize: 13))));
    return _list(rows);
  }

  static final _wordRe = RegExp(r'[\p{L}\p{M}]+(?:-[\p{L}\p{M}]+)*', unicode: true);

  /// Текст стиха, формы слова — подсвечены
  static TextSpan _marked(String text, Set<String> forms, Palette pal) {
    final spans = <TextSpan>[];
    var at = 0;
    for (final m in _wordRe.allMatches(text)) {
      if (!forms.contains(m[0]!.toLowerCase())) continue;
      if (m.start > at) spans.add(TextSpan(text: text.substring(at, m.start)));
      spans.add(TextSpan(text: m[0], style: TextStyle(fontWeight: FontWeight.w700, backgroundColor: const Color(0x59FFD60A))));
      at = m.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return TextSpan(children: spans);
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }
}

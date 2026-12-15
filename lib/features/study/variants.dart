// «Разночтения» (core/variants.js и VariantsSheet.jsx веб-версии): стих в девяти печатных изданиях греческого
// Нового Завета — Textus Receptus, византийский текст и критические издания. Одинаковые по тексту издания — одной
// карточкой; у остальных цветом показано, чем они отличаются от образца. «Вся глава» — стихи, где издания расходятся.
// Таблицы — aobible.app/variants/<книга>.json (scripts/build_variants.py веб-версии): грузим при первом открытии
// книги и храним на устройстве. Сравнение — по словам без ударений, придыханий, регистра и знаков препинания.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import '../../core/books.dart';
import '../../core/i18n.dart';
import '../../core/settings.dart';
import '../../ui/ios_style.dart';
import '../../ui/kit.dart';
import 'greek_nfd.dart';
import 'sheet.dart';
import 'study_data.dart' show fmtRef;

class Edition {
  const Edition(this.id, this.trad, this.ru, this.en, this.year, this.abbr);
  final String id, trad, ru, en, year, abbr;
  String get label => '${const {'ru', 'uk', 'be'}.contains(currentLang) ? ru : en} $year';
}

const editions = [
  Edition('stephanus1550', 'tr', 'Стефанус', 'Stephanus', '1550', 'TR 1550'),
  Edition('elzevir1624', 'tr', 'Эльзевир', 'Elzevir', '1624', 'Elz 1624'),
  Edition('tr1894', 'tr', 'Скривенер', 'Scrivener', '1894', 'TR 1894'),
  Edition('byz-rp2018', 'byz', 'Робинсон — Пирпонт', 'Robinson–Pierpont', '2018', 'RP 2018'),
  Edition('antoniades1904', 'byz', 'Патриарший текст', 'Patriarchal Text', '1904', 'PT 1904'),
  Edition('tregelles', 'crit', 'Трегеллес', 'Tregelles', '1857–1879', 'Treg'),
  Edition('tischendorf', 'crit', 'Тишендорф', 'Tischendorf', '1869–1872', 'Tisch'),
  Edition('wh1881', 'crit', 'Уэсткотт — Хорт', 'Westcott–Hort', '1881', 'WH'),
  Edition('sblgnt', 'crit', 'SBLGNT', 'SBLGNT', '2010', 'SBLGNT'),
];
final _ed = {for (final e in editions) e.id: e};
const _bases = ['stephanus1550', 'byz-rp2018', 'sblgnt'];
const _tradShort = {'tr': 'Textus Receptus', 'byz': 'Византийский', 'crit': 'Критический'};
const _kinds = ['add', 'miss', 'rep', 'gram', 'move', 'spell'];
const _kindLabel = {'add': 'добавлено', 'miss': 'пропущено', 'rep': 'другое слово', 'gram': 'другая форма', 'move': 'другой порядок', 'spell': 'написание'};
const _kindHint = {
  'add': 'Слово есть в этом издании, но нет в том, с которым сравниваем.',
  'miss': 'Слова в этом издании нет — оно показано зачёркнутым на своём месте.',
  'rep': 'На этом месте другое слово.',
  'gram': 'То же слово в другой грамматической форме (число, время, падеж).',
  'move': 'Слово стоит в другом месте стиха.',
  'spell': 'То же слово, другое написание: подвижное ν, элизия, написание имён.',
};

// ——— данные ———
final _cache = <String, Future<Map<String, dynamic>>>{};
Future<Map<String, dynamic>> loadVariants(String book) => _cache[book] ??= () async {
      final dir = Directory('${(await getApplicationSupportDirectory()).path}/variants');
      final f = File('${dir.path}/$book.json');
      try {
        final r = await http.get(Uri.parse('https://aobible.app/variants/$book.json')).timeout(const Duration(seconds: 30));
        if (r.statusCode != 200) throw HttpException('${r.statusCode}');
        await dir.create(recursive: true);
        await f.writeAsBytes(r.bodyBytes);
        return jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
      } catch (e) {
        // без связи — то, что уже скачано; нет и его — попробуем в следующий раз
        if (await f.exists()) return jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        _cache.remove(book);
        rethrow;
      }
    }();

class W {
  W(this.pre, this.w, this.strong, this.post) : k = key(w);
  final String pre, w, strong, post, k;
}

final _letter = RegExp(r'\p{L}', unicode: true);
final _upper = RegExp(r'^\p{Lu}', unicode: true);

/// Ключ сравнения: без диакритики, регистра, апострофов; конечная сигма — как обычная
String key(String w) {
  final b = StringBuffer();
  for (final ch in w.split('')) {
    for (final x in (greekNfd[ch] ?? ch).split('')) {
      final c = x.codeUnitAt(0);
      if (c >= 0x300 && c <= 0x36F) continue;
      final l = x.toLowerCase();
      if (!_letter.hasMatch(l)) continue;
      b.write(l == 'ς' ? 'σ' : l);
    }
  }
  return b.toString();
}

double _distance(String a, String b) {
  final m = b.length;
  var prev = List<int>.generate(m + 1, (j) => j);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(m + 1, 0)..[0] = i;
    for (var j = 1; j <= m; j++) {
      final x = prev[j] + 1, y = cur[j - 1] + 1, z = prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1);
      cur[j] = x < y ? (x < z ? x : z) : (y < z ? y : z);
    }
    prev = cur;
  }
  final n = [1, a.length, m].reduce((p, q) => p > q ? p : q);
  return prev[m] / n;
}

bool _sameSpelling(String a, String b, String wa, String wb) {
  if (a == b) return true;
  String nu(String x) => x.replaceFirst(RegExp(r'[νσ]$'), '');
  if (nu(a) == nu(b)) return true; // подвижное ν, ς
  final s = a.length <= b.length ? a : b, l = a.length <= b.length ? b : a;
  if (s.length <= 4 && l.startsWith(s) && l.length - s.length <= 2) return true; // элизия
  String asp(String x) => x.replaceFirst(RegExp(r'θ$'), 'τ').replaceFirst(RegExp(r'φ$'), 'π').replaceFirst(RegExp(r'χ$'), 'κ');
  if (asp(a) == asp(b)) return true;
  if (_upper.hasMatch(wa) && _upper.hasMatch(wb)) return true; // имена собственные
  return false;
}

/// Слова стиха в издании; 0 — стиха нет, null — такого номера нет (как в таблице)
Object? editionWords(List row, int i) {
  final ids = row[i + 1];
  if (ids is! List) return ids;
  final words = row[0] as List;
  return [
    for (final n in ids)
      () {
        final p = (words[n as int] as String).split('|');
        String at(int k) => k < p.length ? p[k] : '';
        return W(at(0), at(1), at(2), at(3));
      }(),
  ];
}

class Item {
  Item(this.t, this.k, {this.was, this.ghost = false});
  final W t;
  String k;
  final W? was;
  final bool ghost;
}

class Cmp {
  Cmp(this.items, this.counts);
  final List<Item> items;
  final Map<String, int> counts;
}

Cmp compare(List<W> base, List<W> other) {
  final n = base.length, m = other.length;
  final L = List.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      L[i][j] = base[i].k == other[j].k ? L[i + 1][j + 1] + 1 : (L[i + 1][j] > L[i][j + 1] ? L[i + 1][j] : L[i][j + 1]);
    }
  }
  final out = <Item>[];
  var D = <W>[], I = <W>[];
  void flush() {
    final usedD = <W>{};
    final kind = <W, (String, W?)>{};
    for (final y in I) {
      for (final x in D) {
        if (!usedD.contains(x) && y.strong.isNotEmpty && x.strong == y.strong) {
          usedD.add(x);
          kind[y] = (_sameSpelling(x.k, y.k, x.w, y.w) ? 'spell' : 'gram', x);
          break;
        }
      }
    }
    final freeD = D.where((d) => !usedD.contains(d)).toList();
    for (final x in [...freeD]) {
      W? best;
      var bd = 0.5;
      for (final y in I) {
        if (kind.containsKey(y)) continue;
        final d = _distance(x.k, y.k);
        if (d <= bd) {
          bd = d;
          best = y;
        }
      }
      if (best == null) continue;
      freeD.remove(x);
      final sp = (x.strong.isEmpty || best.strong.isEmpty || x.strong == best.strong) && _sameSpelling(x.k, best.k, x.w, best.w);
      kind[best] = (sp ? 'spell' : (x.strong.isNotEmpty && x.strong == best.strong ? 'gram' : 'rep'), x);
    }
    for (final y in I) {
      if (kind.containsKey(y)) continue;
      if (freeD.isEmpty) {
        kind[y] = ('add', null);
        continue;
      }
      final x = freeD.removeAt(0);
      final sp = (x.strong.isEmpty || y.strong.isEmpty || x.strong == y.strong) && _sameSpelling(x.k, y.k, x.w, y.w);
      kind[y] = (sp ? 'spell' : 'rep', x);
    }
    for (final x in freeD) {
      out.add(Item(x, 'miss', ghost: true));
    }
    for (final y in I) {
      out.add(Item(y, kind[y]!.$1, was: kind[y]!.$2));
    }
    D = [];
    I = [];
  }

  var i = 0, j = 0;
  while (i < n || j < m) {
    if (i < n && j < m && base[i].k == other[j].k) {
      flush();
      out.add(Item(other[j], 'same'));
      i++;
      j++;
    } else if (j < m && (i >= n || L[i][j + 1] >= L[i + 1][j])) {
      I.add(other[j]);
      j++;
    } else {
      D.add(base[i]);
      i++;
    }
  }
  flush();
  // порядок слов: добавленное слово, которое в этом же стихе числится пропавшим, — перестановка
  final ghosts = out.where((x) => x.k == 'miss').toList();
  for (final x in out) {
    if (x.k != 'add') continue;
    for (final g in ghosts) {
      if (g.k == 'miss' && g.t.k == x.t.k) {
        g.k = 'move';
        x.k = 'move';
        break;
      }
    }
  }
  final counts = {for (final k in _kinds) k: 0};
  for (final x in out) {
    if (x.k != 'same' && !(x.ghost && x.k == 'move')) counts[x.k] = counts[x.k]! + 1;
  }
  return Cmp(out, counts);
}

bool significant(Map<String, int> c) => c['add']! + c['miss']! + c['rep']! + c['gram']! + c['move']! > 0;

class Group {
  Group(this.sig, this.words);
  final String sig;
  final Object? words; // List<W>, 0 или null
  final ids = <String>[];
  bool base = false;
  Cmp? cmp;
}

List<Group>? verseVariants(Map<String, dynamic> table, int c, int v, String baseId) {
  final row = (table['v'] as Map)['$c:$v'] as List?;
  if (row == null) return null;
  final eds = (table['eds'] as List).cast<String>();
  final bi = !eds.contains(baseId) ? 0 : eds.indexOf(baseId);
  final base = editionWords(row, bi);
  final groups = <Group>[];
  for (var i = 0; i < eds.length; i++) {
    final words = editionWords(row, i);
    final sig = words is List<W> ? words.map((w) => w.k).join(' ') : '$words';
    var g = groups.where((x) => x.sig == sig).firstOrNull;
    if (g == null) groups.add(g = Group(sig, words));
    g.ids.add(eds[i]);
  }
  for (final g in groups) {
    g.base = g.ids.contains(eds[bi]);
    if (g.base || g.words is! List<W> || base is! List<W>) continue;
    g.cmp = compare(base, g.words as List<W>);
  }
  return groups;
}

class ChapterDiff {
  ChapterDiff(this.v);
  final int v;
  final missingIn = <String>[], addedIn = <String>[], differ = <String>[];
}

List<ChapterDiff> chapterVariants(Map<String, dynamic> table, int c, String baseId) {
  final out = <ChapterDiff>[];
  final eds = (table['eds'] as List).cast<String>();
  final bi = !eds.contains(baseId) ? 0 : eds.indexOf(baseId);
  for (final MapEntry(key: ref, value: row) in (table['v'] as Map).entries) {
    final p = (ref as String).split(':');
    if (int.parse(p[0]) != c) continue;
    final base = editionWords(row as List, bi);
    final d = ChapterDiff(int.parse(p[1]));
    for (var i = 0; i < eds.length; i++) {
      if (i == bi) continue;
      final w = editionWords(row, i);
      if (w is! List<W> && base is List<W>) {
        d.missingIn.add(eds[i]);
      } else if (w is List<W> && base is! List<W>) {
        d.addedIn.add(eds[i]);
      } else if (w is List<W> && base is List<W> && significant(compare(base, w).counts)) {
        d.differ.add(eds[i]);
      }
    }
    if (d.missingIn.isNotEmpty || d.addedIn.isNotEmpty || d.differ.isNotEmpty) out.add(d);
  }
  out.sort((a, b) => a.v.compareTo(b.v));
  return out;
}

// ——— окно ———
Future<void> openVariants(BuildContext context, VerseRef at) => showSheet(context, VariantsSheet(at: at), size: SheetSize.tall);

class VariantsSheet extends ConsumerStatefulWidget {
  const VariantsSheet({super.key, required this.at});
  final VerseRef at;
  @override
  ConsumerState<VariantsSheet> createState() => _VariantsSheetState();
}

class _VariantsSheetState extends ConsumerState<VariantsSheet> {
  late VerseRef _ref = widget.at;
  String _tab = 'verse';
  String _base = _bases.contains(prefs.getString('variantsBase')) ? prefs.getString('variantsBase')! : 'stephanus1550';
  Map<String, dynamic>? _table;
  bool _failed = false, _legend = false;

  @override
  void initState() {
    super.initState();
    loadVariants(_ref.book).then((d) => mounted ? setState(() => _table = d) : null, onError: (_) => mounted ? setState(() => _failed = true) : null);
  }

  static const _colors = {'add': Color(0xFF3FA465), 'miss': Color(0xFFD0453A), 'rep': Color(0xFFF2A65A), 'gram': Color(0xFF4F86D6), 'move': Color(0xFF9A6BD6)};
  static const _alpha = {'add': 0.26, 'miss': 0.12, 'rep': 0.38, 'gram': 0.22, 'move': 0.24};
  static const _tradColor = {'tr': Color(0xFFC98A2B), 'byz': Color(0xFF8A63C9), 'crit': Color(0xFF2F8F83)};

  TextStyle _kindStyle(Palette pal, String k) {
    if (k == 'spell') return TextStyle(decoration: TextDecoration.underline, decorationStyle: TextDecorationStyle.dotted, decorationColor: pal.muted);
    final bg = tint(_colors[k]!, pal.panel, _alpha[k]!);
    return k == 'miss'
        ? TextStyle(backgroundColor: bg, color: pal.muted, decoration: TextDecoration.lineThrough, decorationColor: _colors[k])
        : TextStyle(backgroundColor: bg);
  }

  Widget _chip(Palette pal, String text, Color bg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
        child: Text(text, style: TextStyle(color: pal.text, fontSize: 12.5, fontWeight: FontWeight.w600)),
      );

  Widget _group(Palette pal, Group g) {
    final words = g.words;
    final greek = TextStyle(color: pal.text, fontSize: 18, height: 1.6, fontFamily: 'Noto Serif');
    Widget text;
    if (words is! List<W>) {
      text = Text(words == 0 ? t('Этого стиха нет в издании.') : t('В издании нет стиха с таким номером.'), style: TextStyle(color: pal.muted, fontSize: 14.5));
    } else if (g.cmp == null) {
      text = Text(words.map((x) => '${x.pre}${x.w}${x.post}').join(' '), style: greek);
    } else {
      text = Text.rich(TextSpan(style: greek, children: [
        for (final (i, x) in g.cmp!.items.indexed) ...[
          if (i > 0) const TextSpan(text: ' '),
          x.k == 'same' ? TextSpan(text: '${x.t.pre}${x.t.w}${x.t.post}') : TextSpan(text: x.ghost ? x.t.w : '${x.t.pre}${x.t.w}${x.t.post}', style: _kindStyle(pal, x.k)),
        ],
      ]));
    }
    Widget foot;
    if (words is! List<W>) {
      foot = const SizedBox.shrink();
    } else if (g.base) {
      foot = Text(t('С этим изданием сравниваются остальные'), style: TextStyle(color: pal.muted, fontSize: 12.5));
    } else if (g.cmp == null) {
      foot = Text(t('Стих есть только здесь'), style: TextStyle(color: pal.muted, fontSize: 12.5));
    } else {
      final parts = [for (final k in _kinds) if (g.cmp!.counts[k]! > 0) k];
      foot = parts.isEmpty
          ? Text(t('Отличий нет'), style: TextStyle(color: pal.muted, fontSize: 12.5))
          : Wrap(spacing: 6, runSpacing: 4, children: [
              for (final k in parts)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5),
                  decoration: BoxDecoration(color: k == 'spell' ? tint(pal.text, pal.panel, 0.06) : tint(_colors[k]!, pal.panel, _alpha[k]!), borderRadius: BorderRadius.circular(4)),
                  child: Text('${t(_kindLabel[k]!)} ${g.cmp!.counts[k]}', style: TextStyle(color: pal.text, fontSize: 12.5)),
                ),
            ]);
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(color: g.base ? tint(pal.accent, pal.panel, 0.08) : tint(pal.text, pal.panel, 0.04), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 5, runSpacing: 4, children: [for (final id in g.ids) _chip(pal, _ed[id]!.label, tint(_tradColor[_ed[id]!.trad]!, pal.panel, 0.2))]),
        const SizedBox(height: 6),
        text,
        const SizedBox(height: 6),
        foot,
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = ref.watch(settingsProvider.select((s) => s.palette));
    final table = _table;
    final body = <Widget>[
      Segmented<String>(options: [('verse', t('Стих')), ('chapter', t('Вся глава'))], value: _tab, onChanged: (v) => setState(() => _tab = v)),
      Text(t('Сравнивать с'), style: TextStyle(color: pal.text, fontSize: 14.5, fontWeight: FontWeight.w600)),
      Segmented<String>(
        options: [for (final id in _bases) (id, t(_tradShort[_ed[id]!.trad]!))],
        value: _base,
        onChanged: (v) {
          setState(() => _base = v);
          prefs.setString('variantsBase', v);
        },
      ),
      Text(t('Образец — {name}: остальные издания показаны отличиями от него.', {'name': _ed[_base]!.label}), style: TextStyle(color: pal.muted, fontSize: 13.5, height: 1.4)),
    ];
    if (_failed) {
      body.add(Empty(icon: LucideIcons.gitCompare, title: t('Не удалось загрузить разночтения. Проверьте связь и откройте окно ещё раз.')));
    } else if (table == null) {
      body.add(const Padding(padding: EdgeInsets.symmetric(vertical: 32), child: Center(child: Spinner(size: 24))));
    } else if (_tab == 'chapter') {
      final list = chapterVariants(table, _ref.chapter, _base);
      if (list.isEmpty) body.add(Empty(icon: LucideIcons.gitCompare, title: t('В этой главе издания не расходятся по существу.')));
      for (final x in list) {
        String abbr(List<String> ids) => ids.map((id) => _ed[id]!.abbr).join(', ');
        final sub = [
          if (x.missingIn.isNotEmpty) t('Нет стиха: {list}', {'list': abbr(x.missingIn)}),
          if (x.addedIn.isNotEmpty) t('Есть только в: {list}', {'list': abbr(x.addedIn)}),
          if (x.differ.isNotEmpty) t('Другие слова: {list}', {'list': abbr(x.differ)}),
        ].join('; ');
        body.add(Material(
          color: tint(pal.text, pal.panel, 0.04),
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => setState(() {
              _ref = VerseRef(_ref.book, _ref.chapter, x.v);
              _tab = 'verse';
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(fmtRef(VerseRef(_ref.book, _ref.chapter, x.v)), style: TextStyle(color: pal.text, fontSize: 15, fontWeight: FontWeight.w600)),
                    Text(sub, style: TextStyle(color: pal.muted, fontSize: 13)),
                  ]),
                ),
                AIcon(ico(LucideIcons.chevronRight), size: 16, color: pal.muted),
              ]),
            ),
          ),
        ));
      }
    } else {
      final groups = verseVariants(table, _ref.chapter, _ref.verse, _base);
      if (groups == null) {
        body.add(Empty(icon: LucideIcons.gitCompare, title: t('Этого стиха нет ни в одном из изданий.')));
      } else {
        for (final g in groups) {
          body.add(_group(pal, g));
        }
        if (groups.any((g) => g.words is List<W> && (g.words as List<W>).any((w) => w.pre.contains('[') || w.pre.contains('⟦')))) {
          body.add(Text(t('Квадратные скобки [ ] и ⟦ ⟧ ставит сам издатель: эти слова он считает сомнительными.'), style: TextStyle(color: pal.muted, fontSize: 13.5, height: 1.45)));
        }
        body.add(InkWell(
          onTap: () => setState(() => _legend = !_legend),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              Expanded(child: Text(t('Что означают цвета'), style: TextStyle(color: pal.text, fontSize: 14.5, fontWeight: FontWeight.w600))),
              AIcon(ico(_legend ? LucideIcons.chevronUp : LucideIcons.chevronDown), size: 18, color: pal.muted),
            ]),
          ),
        ));
        if (_legend) {
          for (final k in _kinds) {
            body.add(Text.rich(TextSpan(style: TextStyle(color: pal.muted, fontSize: 14, height: 1.45), children: [
              TextSpan(text: t(_kindLabel[k]!), style: _kindStyle(pal, k).copyWith(color: pal.text)),
              TextSpan(text: ' — ${t(_kindHint[k]!)}'),
            ])));
          }
        }
      }
    }
    // Короткая инструкция — всегда внизу
    body.add(Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(color: tint(pal.text, pal.panel, 0.04), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(t('Как пользоваться'), style: TextStyle(color: pal.text, fontSize: 14.5, fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        for (final (i, s) in [
          'Верхняя карточка — образец. Остальные издания сравниваются с ним.',
          'Издания с одинаковым текстом собраны в одну карточку: их названия — вверху карточки.',
          'Цветом выделено, чем текст отличается от образца. Зачёркнуто — этого слова в издании нет.',
          '«Сравнивать с» меняет образец. «Вся глава» показывает все стихи главы, где издания расходятся.',
        ].indexed)
          Padding(
            padding: const EdgeInsets.only(top: 3),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 20, child: Text('${i + 1}.', style: TextStyle(color: pal.accent, fontSize: 14, fontWeight: FontWeight.w600))),
              Expanded(child: Text(t(s), style: TextStyle(color: pal.muted, fontSize: 14, height: 1.45))),
            ]),
          ),
      ]),
    ));
    body.add(Text(t('Сравниваются печатные издания греческого текста, а не рукописи и не переводы. Ударения, придыхания и знаки препинания не учитываются.'), style: TextStyle(color: pal.muted, fontSize: 13.5, height: 1.45)));
    return SheetScaffold(title: t('Разночтения'), subtitle: fmtRef(_ref, full: true), body: SheetList(gap: 10, children: body));
  }
}

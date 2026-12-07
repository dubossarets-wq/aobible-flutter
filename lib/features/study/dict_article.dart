// Статья словаря в одном виде для всех словарей (как у Дворецкого): номер значения колонкой, подпункты с отступом.
// RichArticle — статьи с готовой структурой (поле rich: Дворецкий, Вейсман), SenseList — разбор обычного текста
// (то же в вебе: core/senses.js и в Swift: DictFormat.senses).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/i18n.dart';
import '../../core/settings.dart';

/// Значение: номер (если есть), уровень подпункта, текст; under — продолжение значения, вровень с его текстом
class Sense {
  const Sense(this.n, this.level, this.text, {this.under = false});
  final String? n;
  final int level;
  final String text;
  final bool under;
}

final _markers = [
  RegExp(r'^([IVX]{1,5}\.)\s+'),
  RegExp(r'^\(?(\d{1,2}[.)])\s+'),
  RegExp(r'^\(?([a-zа-е]\))\s+'),
  RegExp(r'^[→•-]\s+'),
];
final _inline = RegExp(r'(^|\s)\(?(\d{1,2})\)(?=\s)');
final _bar = RegExp(r'\s*(?:\|\||‖)\s*');

List<String> _trimmed(Iterable<String> list) => [for (final s in list) if (s.trim().isNotEmpty) s.trim()];

/// «1) … 2) …» внутри абзаца — каждый пункт отдельно (только если номера идут по порядку с единицы)
List<String> _splitInline(String s) {
  final cuts = <int>[];
  var want = 1;
  for (final m in _inline.allMatches(s)) {
    if (int.parse(m[2]!) != want) continue;
    cuts.add(m.start + m[1]!.length);
    want++;
  }
  if (cuts.length < 2) return [s];
  return _trimmed([s.substring(0, cuts.first), for (final (i, c) in cuts.indexed) s.substring(c, i + 1 < cuts.length ? cuts[i + 1] : s.length)]);
}

/// Части через «;» вне скобок (значения у Стронга)
List<String> _splitSemicolons(String s) {
  final out = <String>[];
  var depth = 0, last = 0;
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (c == '(' || c == '[') {
      depth++;
    } else if ((c == ')' || c == ']') && depth > 0) {
      depth--;
    } else if (c == ';' && depth == 0 && i + 1 < s.length && s[i + 1] == ' ') {
      out.add(s.substring(last, i + 1));
      last = i + 1;
    }
  }
  out.add(s.substring(last));
  return _trimmed(out);
}

List<Sense> senses(String text, {bool semicolons = false}) {
  final items = <(int?, String?, String)>[];
  for (final para in text.split('\n')) {
    final barred = _trimmed(para.split(_bar));
    for (final (bi, part) in barred.indexed) {
      for (final piece in _splitInline(part)) {
        var found = false;
        for (final (kind, re) in _markers.indexed) {
          final m = re.firstMatch(piece);
          if (m == null) continue;
          items.add((kind, m.groupCount > 0 ? m[1] : '•', piece.substring(m.end)));
          found = true;
          break;
        }
        if (!found) items.add(barred.length > 1 ? (1, '${bi + 1}.', piece) : (null, null, piece));
      }
    }
  }
  if (semicolons && items.length == 1 && items.first.$1 == null) {
    final parts = _splitSemicolons(items.first.$3);
    if (parts.length > 1) return [for (final (i, p) in parts.indexed) Sense('${i + 1}.', 0, p)];
  }
  final present = {for (final x in items) if (x.$1 != null) x.$1!}.toList()..sort();
  var level = 0;
  var seen = false;
  final out = <Sense>[];
  for (final (kind, n, t) in items) {
    if (kind != null) {
      level = present.indexOf(kind);
      seen = true;
      out.add(Sense(n, level, t));
    } else {
      out.add(Sense(null, seen ? level : 0, t, under: seen));
    }
  }
  return out;
}

double _numberWidth(Iterable<String?> numbers) {
  var longest = 0;
  for (final n in numbers) {
    if (n != null && n.length > longest) longest = n.length;
  }
  return longest == 0 ? 0 : longest * 9.0 + 3;
}

Widget _numbered(Color accent, double width, String? n, int level, Widget child) => Padding(
      padding: EdgeInsets.only(left: level * 14.0),
      child: width == 0
          ? child
          : Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
              SizedBox(width: width, child: Text(n ?? '', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: accent))),
              const SizedBox(width: 4),
              Expanded(child: child),
            ]),
    );

Widget _spaced(List<Widget> list, [double gap = 12]) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (final (i, w) in list.indexed) ...[if (i > 0) SizedBox(height: gap), w],
    ]);

/// Значения обычной статьи; builder — текст значения со ссылками, limit — сколько показать (свёрнутый вид)
class SenseList extends ConsumerWidget {
  const SenseList(this.text, {super.key, required this.builder, this.semicolons = false, this.limit});
  final String text;
  final Widget Function(String text) builder;
  final bool semicolons;
  final int? limit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(settingsProvider.select((s) => s.palette)).accent;
    final list = senses(text, semicolons: semicolons);
    final width = _numberWidth(list.map((b) => b.n));
    return _spaced([
      for (final b in list.take(limit ?? list.length))
        b.n != null || b.under ? _numbered(accent, width, b.n, b.level, builder(b.text)) : builder(b.text),
    ]);
  }
}

/// Статья с готовой структурой (поле rich)
class RichArticle extends ConsumerWidget {
  const RichArticle(this.blocks, {super.key, this.limit});
  final List blocks;
  final int? limit;

  static const _serif = 'serif';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = ref.watch(settingsProvider.select((s) => s.palette));
    final base = TextStyle(fontSize: 17, height: 1.45, color: pal.text);
    TextSpan span(String text, String style) => TextSpan(
          text: text,
          style: switch (style) {
            'g' => const TextStyle(fontFamily: _serif, fontSize: 18),
            'k' => TextStyle(fontFamily: _serif, fontSize: 18, fontWeight: FontWeight.w600, backgroundColor: pal.accent.withValues(alpha: 0.13)),
            'h' => const TextStyle(fontFamily: _serif, fontSize: 23, fontWeight: FontWeight.w700),
            'b' => const TextStyle(fontWeight: FontWeight.w600),
            'i' => TextStyle(fontSize: 15, fontStyle: FontStyle.italic, color: pal.muted),
            'a' => TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: pal.muted),
            _ => null,
          },
        );
    Widget line(Object? spans, [TextStyle? style]) => Text.rich(TextSpan(style: style ?? base, children: [
          for (final p in (spans as List?) ?? const [])
            if (p is List && p.length >= 2) span('${p[0]}', '${p[1]}'),
        ]));
    final label = TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: pal.muted);
    final muted = TextStyle(fontSize: 14, height: 1.45, color: pal.muted);
    final width = _numberWidth(blocks.map((b) => (b as Map)['n'] as String?));
    final out = <Widget>[];
    var count = 0;
    for (final raw in blocks) {
      final b = raw as Map;
      final k = b['k'];
      if (limit != null && k == 'legend') continue;
      if (limit != null && k == 's' && ++count > limit!) break;
      switch (k) {
        case 'h' || 'p':
          out.add(line(b['s']));
        case 'hr':
          out.add(Divider(height: 1, color: pal.line));
        case 'f':
          out.add(_spaced([
            for (final r in (b['rows'] as List?) ?? const [])
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [Text('${(r as Map)['label'] ?? ''}', style: label), line(r['s'])]),
          ], 6));
        case 'legend':
          out.add(Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Divider(height: 1, color: pal.line),
            const SizedBox(height: 8),
            Text(t('Авторы примеров'), style: label),
            Text([for (final a in (b['a'] as List?) ?? const []) '${(a as List)[0]} (${a[1]})'].join(', '), style: muted),
          ]));
        default:
          final meaning = (b['m'] as List?) ?? const [];
          final body = _spaced([
            if (meaning.isNotEmpty) line(meaning),
            if (b['au'] != null) Text('${b['au']}', style: muted),
            for (final x in (b['x'] as List?) ?? const [])
              Container(
                padding: const EdgeInsets.only(left: 10),
                decoration: BoxDecoration(border: Border(left: BorderSide(width: 3, color: pal.accent.withValues(alpha: 0.35)))),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  line((x as Map)['q']),
                  if (((x['t'] as List?) ?? const []).isNotEmpty) line(x['t'], muted),
                ]),
              ),
          ], 6);
          out.add(_numbered(pal.accent, width, b['n'] as String?, (b['l'] as int?) ?? 0, body));
      }
    }
    return _spaced(out);
  }
}

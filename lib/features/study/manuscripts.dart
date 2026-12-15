// «Рукописи» (ManuscriptsSheet.jsx, manuscripts.js, sinaiticus.js веб-версии): в каких древних рукописях есть стих,
// у каждой — ссылка на страницу этого стиха на сайте владельца снимков. Сами снимки приложение не хранит и не
// показывает: права у библиотек, они разрешают смотреть снимки только на своих сайтах.
// Таблицы — копии из веб-версии (src/core/manuscripts.json, sinaiticus.json → assets/manuscripts/;
// собирает их scripts/build_manuscripts.py и build_sinaiticus.py):
//   nt — рукописи НЗ у INTF (Мюнстер) и отрезки стихов на одной странице: книга → [[рукопись, с гл., с ст., по гл., по ст., страница]];
//   ot — Ленинградский кодекс: ok — главы со ссылкой, m — где нумерация расходится с еврейской (Псалтирь, Иоиль,
//        Наум, Малахия), p — листы кодекса; ссылка — на цветной снимок листа на manuscripts.sefaria.org;
//   Синайский кодекс — свой сайт (codexsinaiticus.org); с 15.12.2026 он не отвечает, поэтому окно проверяет его.
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../core/books.dart';
import '../../core/i18n.dart';
import '../../core/settings.dart';
import '../../ui/ios_style.dart';
import '../../ui/kit.dart';
import 'sheet.dart';
import 'study_data.dart' show fmtRef;

class Manuscript {
  const Manuscript({required this.key, required this.sign, required this.year, required this.when, required this.name, required this.sub, required this.url});
  final String key, sign, when, name, sub, url;
  final int year;
}

class ManuscriptData {
  static Map<String, dynamic>? _ms;
  static Map<String, dynamic>? _sin;
  static Future<void>? _loading;

  static Future<void> ensure() => _loading ??= () async {
        _ms = jsonDecode(await rootBundle.loadString('assets/manuscripts/manuscripts.json')) as Map<String, dynamic>;
        _sin = jsonDecode(await rootBundle.loadString('assets/manuscripts/sinaiticus.json')) as Map<String, dynamic>;
      }();

  static bool get ready => _ms != null && _sin != null;
}

const _ru = {'ru', 'uk', 'be'};
const _ntvmr = 'https://ntvmr.uni-muenster.de/manuscript-workspace';
const _siteLang = {'ru': 'ru', 'uk': 'ru', 'be': 'ru', 'de': 'de'};

bool _isNT(String book) => Books.instance.meta(book).testament == 'NT';

bool _inRun(int c, int v, List r) {
  final c1 = r[1] as int, v1 = r[2] as int, c2 = r[3] as int, v2 = r[4] as int;
  return (c > c1 || (c == c1 && v >= v1)) && (c < c2 || (c == c2 && v <= v2));
}

/// Адрес стиха на сайте Синайского кодекса или null, если этого места в кодексе нет (sinaiticus.js)
String? sinaiticusUrl(VerseRef ref) {
  final b = (ManuscriptData._sin?['books'] as Map?)?[ref.book] as Map?;
  if (b == null) return null;
  var c = ref.chapter, v = ref.verse;
  for (final m in (b['map'] as List?) ?? const []) {
    final sc = m[0] as int, sv = m[1] as int, tc = m[2] as int, tv = m[3] as int, n = m[4] as int;
    if (sc == ref.chapter && ref.verse >= sv && ref.verse < sv + n) {
      c = tc;
      v = tv + (ref.verse - sv);
      break;
    }
  }
  final have = b['have'] as List?;
  if (have != null && !have.any((h) => (c > h[0] || (c == h[0] && v >= h[1])) && (c < h[2] || (c == h[2] && v <= h[3])))) return null;
  final l = _siteLang[currentLang] ?? 'en';
  return 'https://codexsinaiticus.org/$l/manuscript.aspx?book=${b['no']}&chapter=$c&verse=$v&lid=$l&side=r&zoomSlider=0';
}

/// Лист Ленинградского кодекса со стихом: адрес снимка или null (leningradUrl в manuscripts.js)
String? _leningradUrl(VerseRef ref) {
  final o = (ManuscriptData._ms?['ot'] as Map?)?[ref.book] as Map?;
  final pages = o?['p'] as List?;
  if (o == null || pages == null || !(o['ok'] as List).any((r) => ref.chapter >= (r[0] as int) && ref.chapter <= (r[1] as int))) return null;
  var c = ref.chapter, v = ref.verse;
  for (final m in (o['m'] as List?) ?? const []) {
    if (m[0] == ref.chapter && ref.verse >= (m[1] as int) && ref.verse < (m[1] as int) + (m[4] as int)) {
      c = m[2] as int;
      v = (m[3] as int) + (ref.verse - (m[1] as int));
      break;
    }
  }
  // на стыке листов стих бывает на двух — берём лист, где он начинается (первый)
  for (final p in pages) {
    final c1 = p[0] as int, v1 = p[1] as int, c2 = p[2] as int, v2 = p[3] as int;
    if ((c > c1 || (c == c1 && v >= v1)) && (c < c2 || (c == c2 && v <= v2))) return 'https://manuscripts.sefaria.org/leningrad-color/BIB_LENCDX_${p[4]}.jpg';
  }
  return null;
}

/// Рукописи со ссылкой на страницу стиха, от древних к более поздним
List<Manuscript> manuscriptsFor(VerseRef ref) {
  if (!ManuscriptData.ready) return const [];
  final ru = _ru.contains(currentLang);
  final out = <Manuscript>[];
  String century(String c) => t('{n} в.', {'n': c});
  if (_isNT(ref.book)) {
    final nt = ManuscriptData._ms!['nt'] as Map;
    final docs = nt['docs'] as List;
    for (final run in ((nt['runs'] as Map)[ref.book] as List?) ?? const []) {
      if (!_inRun(ref.chapter, ref.verse, run as List)) continue;
      final d = docs[run[0] as int] as Map;
      final n = d['n'] as String;
      if (out.any((x) => x.key == n)) continue; // страница одна: рукопись в таблице может быть двумя отрезками
      out.add(Manuscript(
        key: n,
        sign: n,
        year: d['y'] as int,
        when: century(d['c'] as String),
        name: (ru ? d['name'] : d['ne']) as String,
        sub: (ru ? d['lib'] : d['le']) as String,
        url: '$_ntvmr?docID=${d['id']}&pageID=${run[5]}',
      ));
    }
  } else {
    final url = _leningradUrl(ref);
    if (url != null) {
      out.add(Manuscript(
        key: 'B19a',
        sign: 'B19a',
        year: 1008,
        when: t('{n} г.', {'n': '1008'}),
        name: ru ? 'Ленинградский кодекс' : 'Leningrad Codex',
        sub: ru ? 'Российская национальная библиотека, Санкт-Петербург' : 'National Library of Russia, Saint Petersburg',
        url: url,
      ));
    }
  }
  final sin = sinaiticusUrl(ref);
  if (sin != null) {
    out.add(Manuscript(
      key: '01',
      sign: '01',
      year: 330,
      when: century('IV'),
      name: ru ? 'Синайский кодекс' : 'Codex Sinaiticus',
      sub: ru ? 'Британская библиотека, Лондон, и др.' : 'British Library, London, and others',
      url: sin,
    ));
  }
  out.sort((a, b) => a.year.compareTo(b.year));
  return out;
}

bool hasManuscripts(VerseRef ref) => manuscriptsFor(ref).isNotEmpty;

/// Все рукописи НЗ с этим стихом — список у INTF
String? allNtUrl(VerseRef ref) => _isNT(ref.book) ? '$_ntvmr?indexContent=${ref.book}.${ref.chapter}.${ref.verse}' : null;

// Отвечает ли сайт Синайского кодекса; ответ помним 5 минут
Future<bool>? _sinaiCheck;
DateTime _sinaiAt = DateTime.fromMillisecondsSinceEpoch(0);
Future<bool> checkSinaiticus() {
  if (_sinaiCheck == null || DateTime.now().difference(_sinaiAt).inMinutes >= 5) {
    _sinaiAt = DateTime.now();
    _sinaiCheck = http.head(Uri.parse('https://codexsinaiticus.org/favicon.ico')).timeout(const Duration(seconds: 6)).then((_) => true, onError: (_) => false);
  }
  return _sinaiCheck!;
}

Future<void> _open(String url) => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);

Future<void> openManuscripts(BuildContext context, VerseRef at) async {
  await ManuscriptData.ensure();
  if (!context.mounted) return;
  await showSheet(context, ManuscriptsSheet(at: at));
}

class ManuscriptsSheet extends ConsumerStatefulWidget {
  const ManuscriptsSheet({super.key, required this.at});
  final VerseRef at;
  @override
  ConsumerState<ManuscriptsSheet> createState() => _ManuscriptsSheetState();
}

class _ManuscriptsSheetState extends ConsumerState<ManuscriptsSheet> {
  bool _sinaiUp = true;

  @override
  void initState() {
    super.initState();
    if (manuscriptsFor(widget.at).any((m) => m.key == '01')) {
      checkSinaiticus().then((ok) {
        if (mounted && !ok) setState(() => _sinaiUp = false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = ref.watch(settingsProvider.select((s) => s.palette));
    final items = manuscriptsFor(widget.at);
    final all = allNtUrl(widget.at);
    Widget row({String? sign, required String name, required String sub, required String url, bool off = false, bool light = false}) {
      final dim = off ? 0.55 : 1.0;
      return Material(
        color: tint(pal.text, pal.panel, 0.05),
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => _open(url),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 56),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(children: [
                if (sign != null) ...[
                  Opacity(
                    opacity: dim,
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 44),
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(color: tint(pal.accent, pal.panel, 0.16), borderRadius: BorderRadius.circular(6)),
                      child: Text(sign, textAlign: TextAlign.center, style: TextStyle(color: pal.text, fontSize: 13, fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Opacity(opacity: dim, child: Text(name, style: TextStyle(color: pal.text, fontSize: 15.5, fontWeight: light ? FontWeight.w500 : FontWeight.w600))),
                    const SizedBox(height: 1),
                    Text(sub, style: TextStyle(color: pal.muted, fontSize: 13.4)),
                  ]),
                ),
                const SizedBox(width: 8),
                AIcon(ico(LucideIcons.externalLink), size: 16, color: pal.muted),
              ]),
            ),
          ),
        ),
      );
    }

    final off = !_sinaiUp;
    return SheetScaffold(
      title: t('Рукописи'),
      subtitle: fmtRef(widget.at, full: true),
      body: SheetList(gap: 6, children: [
        if (items.isEmpty) Empty(icon: LucideIcons.bookImage, title: t('Этого стиха нет в рукописях, снимки которых открыты.')),
        for (final m in items)
          row(
            sign: m.sign,
            name: m.name,
            sub: m.key == '01' && off ? t('Сайт кодекса сейчас не отвечает') : '${m.when}, ${m.sub}',
            url: m.url,
            off: m.key == '01' && off,
          ),
        if (all != null) row(name: t('Все рукописи с этим стихом'), sub: t('Список на сайте INTF, Мюнстер'), url: all, light: true),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(t('Снимки хранят библиотеки: приложение открывает нужную страницу на их сайте.'), style: TextStyle(color: pal.muted, fontSize: 14.7, height: 1.5)),
        ),
      ]),
    );
  }
}

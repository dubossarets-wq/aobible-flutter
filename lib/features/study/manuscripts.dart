// «Рукописи» (manuscripts.js, ManuscriptsSheet.jsx, ManuscriptsBrowser.jsx, openManuscripts.js веб-версии):
// в каких древних рукописях есть стих — и раздел «Рукописи»: книга → глава → листы. Снимок листа открывается
// в нашем просмотрщике (image_viewer.dart): картинку приложение грузит прямо с сервера библиотеки, копий у нас нет,
// у снимка подпись, чей он, и ссылка на страницу у владельца. Места стиха на снимке не отмечаем: источники его не дают.
// Таблицы — копии из веб-версии (src/core/manuscripts.json, sinaiticus.json → assets/manuscripts/; собирает
// scripts/build_manuscripts.py): nt — рукописи НЗ у INTF и отрезки стихов на странице, im — сколько страниц со
// снимком; адреса снимков страниц — aobible.app/manuscripts/<docID>.json (грузим, когда понадобились);
// ot — Ленинградский кодекс (листы на manuscripts.sefaria.org). Синайский кодекс в Новом Завете — снимки INTF,
// в Ветхом — ссылка на его сайт (с 15.12.2026 не отвечает, окно это проверяет).
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../../core/books.dart';
import '../../core/i18n.dart';
import '../../core/settings.dart';
import '../../core/versification.dart' show synodalVerses;
import '../../ui/ios_style.dart';
import '../../ui/kit.dart';
import '../../ui/navigator_sheet.dart' show bookCategories, isDcBook;
import 'image_viewer.dart';
import 'sheet.dart';
import 'study_data.dart' show fmtRef;

const _site = 'https://aobible.app';
const _ntvmr = 'https://ntvmr.uni-muenster.de/manuscript-workspace';
const _ru = {'ru', 'uk', 'be'};
const _siteLang = {'ru': 'ru', 'uk': 'ru', 'be': 'ru', 'de': 'de'};
String _lc(String f) => 'https://manuscripts.sefaria.org/leningrad-color/BIB_LENCDX_$f.jpg';

class Leaf {
  const Leaf({this.img, this.folio = '', required this.url, this.note = ''});
  final String? img;
  final String folio, url, note;
}

class Manuscript {
  Manuscript({required this.key, required this.sign, required this.year, required this.when, required this.name, required this.sub, required this.url, this.credit = '', this.doc, this.page, this.img, this.folio = '', this.hasImg = false, this.leaves = const [], this.vk = '', this.mark});
  final String key, sign, when, name, sub, url, credit, folio;
  final int year;
  final int? doc, page;
  final String? img;
  final bool hasImg;
  final List<Leaf> leaves;
  /// стих «Книга.гл.ст» и его место на снимке — [x, y, ширина, высота] в долях снимка (markRects)
  final String vk;
  final List<List<double>>? mark;
  Manuscript copy({String? img, String? folio, bool? hasImg, String? url, List<Leaf>? leaves, String? vk, List<List<double>>? mark}) => Manuscript(
      key: key, sign: sign, year: year, when: when, name: name, sub: sub, url: url ?? this.url, credit: credit, doc: doc, page: page, img: img ?? this.img, folio: folio ?? this.folio, hasImg: hasImg ?? this.hasImg, leaves: leaves ?? this.leaves, vk: vk ?? this.vk, mark: mark ?? this.mark);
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

bool _isNT(String book) => Books.instance.meta(book).testament == 'NT';
bool get _ruUi => _ru.contains(currentLang);
bool _between(int c, int v, int c1, int v1, int c2, int v2) => (c > c1 || (c == c1 && v >= v1)) && (c < c2 || (c == c2 && v <= v2));
bool _inRun(int c, int v, List r) => _between(c, v, r[1] as int, r[2] as int, r[3] as int, r[4] as int);
List _docs() => (ManuscriptData._ms!['nt'] as Map)['docs'] as List;
List _runs(String book) => (((ManuscriptData._ms!['nt'] as Map)['runs'] as Map)[book] as List?) ?? const [];
Map? _ot(String book) => (ManuscriptData._ms?['ot'] as Map?)?[book] as Map?;

/// Подпись листа: «л. 12 об.», «с. 1235» (folioLabel в manuscripts.js)
String folioLabel(String f) {
  if (f.isEmpty) return '';
  final lc = RegExp(r'^F(\d+)([AB])$').firstMatch(f);
  final m = lc != null ? null : RegExp(r'^0*(\d+)([rv])$', caseSensitive: false).firstMatch(f);
  final n = lc?.group(1) ?? m?.group(1);
  if (n != null) {
    final verso = lc != null ? lc.group(2) == 'B' : m!.group(2)!.toLowerCase() == 'v';
    return t(verso ? 'л. {n} об.' : 'л. {n}', {'n': '${int.parse(n)}'});
  }
  return RegExp(r'^\d+$').hasMatch(f) ? t('с. {n}', {'n': '${int.parse(f)}'}) : f;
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
  if (have != null && !have.any((h) => _between(c, v, h[0] as int, h[1] as int, h[2] as int, h[3] as int))) return null;
  final l = _siteLang[currentLang] ?? 'en';
  return 'https://codexsinaiticus.org/$l/manuscript.aspx?book=${b['no']}&chapter=$c&verse=$v&lid=$l&side=r&zoomSlider=0';
}

bool _okChapter(Map? o, int c) => o?['p'] != null && (o!['ok'] as List).any((r) => c >= (r[0] as int) && c <= (r[1] as int));

/// Лист Ленинградского кодекса со стихом: [с гл., с ст., по гл., по ст., лист] или null
List? _leningradPage(String book, int chapter, int verse) {
  final o = _ot(book);
  if (!_okChapter(o, chapter)) return null;
  var c = chapter, v = verse;
  for (final m in (o!['m'] as List?) ?? const []) {
    if (m[0] == chapter && verse >= (m[1] as int) && verse < (m[1] as int) + (m[4] as int)) {
      c = m[2] as int;
      v = (m[3] as int) + (verse - (m[1] as int));
      break;
    }
  }
  // на стыке листов стих бывает на двух — берём лист, где он начинается (первый)
  for (final p in o['p'] as List) {
    if (_between(c, v, p[0] as int, p[1] as int, p[2] as int, p[3] as int)) return p as List;
  }
  return null;
}

String _century(String c) => t('{n} в.', {'n': c});

Manuscript _leningrad({String? img, String folio = '', String url = '', List<Leaf> leaves = const []}) => Manuscript(
      key: 'B19a',
      sign: 'B19a',
      year: 1008,
      when: t('{n} г.', {'n': '1008'}),
      name: _ruUi ? 'Ленинградский кодекс' : 'Leningrad Codex',
      sub: _ruUi ? 'Российская национальная библиотека, Санкт-Петербург' : 'National Library of Russia, Saint Petersburg',
      credit: t('снимок: West Semitic Research, РНБ; Sefaria'),
      url: url,
      img: img,
      folio: folio,
      hasImg: true,
      leaves: leaves,
    );

Manuscript _ntDoc(Map d, {int? page, List<Leaf> leaves = const []}) {
  final lib = (_ruUi ? d['lib'] : d['le']) as String;
  return Manuscript(
    key: d['n'] as String,
    sign: d['n'] as String,
    year: d['y'] as int,
    when: _century(d['c'] as String),
    name: (_ruUi ? d['name'] : d['ne']) as String,
    sub: lib,
    credit: t('снимок: {lib}; INTF, Мюнстер', {'lib': lib}),
    doc: d['id'] as int,
    page: page,
    hasImg: ((d['im'] as int?) ?? 0) > 0,
    url: page == null ? '' : '$_ntvmr?docID=${d['id']}&pageID=$page',
    leaves: leaves,
  );
}

Manuscript _sinai(String url) => Manuscript(
      key: '01',
      sign: '01',
      year: 330,
      when: _century('IV'),
      name: _ruUi ? 'Синайский кодекс' : 'Codex Sinaiticus',
      sub: _ruUi ? 'Британская библиотека, Лондон, и др.' : 'British Library, London, and others',
      url: url,
    );

/// Рукописи со стихом, от древних к более поздним. img у Ленинградского — сразу, у рукописей НЗ — после withImages
List<Manuscript> manuscriptsFor(VerseRef ref) {
  if (!ManuscriptData.ready) return const [];
  final out = <Manuscript>[];
  if (_isNT(ref.book)) {
    final docs = _docs();
    for (final run in _runs(ref.book)) {
      if (!_inRun(ref.chapter, ref.verse, run as List)) continue;
      final d = docs[run[0] as int] as Map;
      if (out.any((x) => x.key == d['n'])) continue; // страница одна: рукопись в таблице может быть двумя отрезками
      out.add(_ntDoc(d, page: run[5] as int).copy(vk: '${ref.book}.${ref.chapter}.${ref.verse}'));
    }
  } else {
    final p = _leningradPage(ref.book, ref.chapter, ref.verse);
    if (p != null) out.add(_leningrad(img: _lc(p[4] as String), folio: p[4] as String, url: _lc(p[4] as String)));
  }
  // Синайский в Новом Завете — со снимками INTF (выше); ссылка на его сайт — только где их нет
  final sin = out.any((x) => x.key == '01') ? null : sinaiticusUrl(ref);
  if (sin != null) out.add(_sinai(sin));
  out.sort((a, b) => a.year.compareTo(b.year));
  return out;
}

bool hasManuscripts(VerseRef ref) => manuscriptsFor(ref).isNotEmpty;

/// Все рукописи НЗ с этим стихом — список у INTF
String? allNtUrl(VerseRef ref) => _isNT(ref.book) ? '$_ntvmr?indexContent=${ref.book}.${ref.chapter}.${ref.verse}' : null;

// Адреса снимков страниц рукописи НЗ: {страница: [адрес, лист]}; не загрузилось — попробуем в следующий раз
final _pageMaps = <int, Future<Map<String, dynamic>>>{};
Future<Map<String, dynamic>> _pageImages(int doc) => _pageMaps[doc] ??= http.get(Uri.parse('$_site/manuscripts/$doc.json')).timeout(const Duration(seconds: 20)).then((r) {
      if (r.statusCode != 200) throw Exception('${r.statusCode}');
      return jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    }).catchError((Object _) {
      _pageMaps.remove(doc);
      return <String, dynamic>{};
    });

// Отметки стихов на снимках (как на сайте, scripts/build_manuscript_marks.py): aobible.app/manuscripts/marks/<docID>.json —
// {страница: {g: [[x0, x1, y0, шаг, строк заголовка, строк] | null, …] (×10000), v: {стих: [кол., строка, кол., строка]}}}.
// Лист есть в файле, только если число строк на снимке сошлось с расшифровкой INTF; иначе — снимок без отметки.
final _markMaps = <int, Future<Map<String, dynamic>>>{};
Future<Map<String, dynamic>> _pageMarks(int doc) => _markMaps[doc] ??= http.get(Uri.parse('$_site/manuscripts/marks/$doc.json')).timeout(const Duration(seconds: 20)).then((r) {
      if (r.statusCode == 404) return <String, dynamic>{}; // у рукописи нет отметок (палимпсест, папирус)
      if (r.statusCode != 200) throw Exception('${r.statusCode}');
      return jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    }).catchError((Object _) {
      _markMaps.remove(doc);
      return <String, dynamic>{};
    });

/// Прямоугольники стиха на снимке листа — по одному на колонку; нет отметки — null (markRects в manuscripts.js)
List<List<double>>? markRects(Map? pg, String key) {
  final v = (pg?['v'] as Map?)?[key] as List?;
  if (v == null) return null;
  final c1 = v[0] as int, l1 = v[1] as int, c2 = v[2] as int, l2 = v[3] as int;
  final grid = pg!['g'] as List;
  final out = <List<double>>[];
  for (var c = c1; c <= c2; c++) {
    if (c - 1 >= grid.length) return null;
    final g = grid[c - 1] as List?;
    if (g == null) continue; // колонка не сошлась с расшифровкой — эта часть стиха без отметки
    final x0 = (g[0] as num).toDouble(), x1 = (g[1] as num).toDouble(), y0 = (g[2] as num).toDouble(), p = (g[3] as num).toDouble();
    final skip = (g[4] as num).toInt(), n = (g[5] as num).toInt();
    final a = math.max(skip + 1, c == c1 ? l1 : 1), b = math.min(n, c == c2 ? l2 : n);
    if (b < a) continue;
    final pad = (x1 - x0) * 0.05;
    final top = y0 + (a - 1 - skip) * p - 0.6 * p, bot = y0 + (b - 1 - skip) * p + 0.48 * p;
    out.add([(x0 - pad) / 1e4, top / 1e4, (x1 - x0 + 2 * pad) / 1e4, (bot - top) / 1e4]);
  }
  return out.isEmpty ? null : out;
}

/// Дописать снимки к рукописям НЗ (и место стиха на снимке); у кого снимка нет — останется ссылка
Future<List<Manuscript>> withImages(List<Manuscript> items) => Future.wait(items.map((m) async {
      if (m.doc == null || !m.hasImg) return m;
      final r = await Future.wait([_pageImages(m.doc!), if (m.vk.isNotEmpty) _pageMarks(m.doc!)]);
      final hit = r[0]['${m.page}'] as List?;
      final mark = r.length > 1 ? markRects(r[1]['${m.page}'] as Map?, m.vk) : null;
      return hit != null ? m.copy(img: hit[0] as String, folio: hit[1] as String, mark: mark) : m.copy(hasImg: false);
    }));

// Отвечает ли сайт Синайского кодекса; ответ помним 5 минут
Future<bool>? _sinaiCheck;
bool? _sinaiLast;
DateTime _sinaiAt = DateTime.fromMillisecondsSinceEpoch(0);
Future<bool> checkSinaiticus() {
  if (_sinaiCheck == null || DateTime.now().difference(_sinaiAt).inMinutes >= 5) {
    _sinaiAt = DateTime.now();
    _sinaiCheck = http.head(Uri.parse('https://codexsinaiticus.org/favicon.ico')).timeout(const Duration(seconds: 6)).then((_) => true, onError: (_) => false).then((ok) => _sinaiLast = ok);
  }
  return _sinaiCheck!;
}

/// Снимок для просмотрщика
Map<String, dynamic> _viewerItem(Manuscript m, {required String img, required String folio, required String url, String note = ''}) => {
      'img': img,
      'title': [m.name, folioLabel(folio)].where((x) => x.isNotEmpty).join(', '),
      'note': note,
      'author': m.when,
      'license': m.credit.isEmpty ? null : m.credit,
      'src': url,
      'srcLabel': t('на сайте библиотеки'),
      'error': t('Снимок не загрузился: сервер библиотеки не отвечает или нет интернета.'),
      'noShare': true,
      if (m.mark != null) 'marks': m.mark,
    };

Future<void> _verseViewer(BuildContext context, VerseRef at, List<Manuscript> shown, {int start = 0}) {
  final r = fmtRef(at);
  final note = t('{ref} — на этом листе; место стиха на снимке не отмечено', {'ref': r});
  final marked = t('{ref} — отмечено жёлтым на снимке', {'ref': r});
  return openImageViewer(context,
      at: at,
      heading: t('Рукописи: {ref}', {'ref': r}),
      start: start,
      prevLabel: t('Предыдущая рукопись'),
      nextLabel: t('Следующая рукопись'),
      items: [for (final m in shown) _viewerItem(m, img: m.img!, folio: m.folio, url: m.url, note: m.mark != null ? marked : note)]);
}

Future<void> _open(String url) => launchUrl(Uri.parse(url), mode: LaunchMode.inAppBrowserView);

/// Меню стиха «Рукописи»: одна рукопись со снимком — сразу снимок, несколько — окно со списком.
/// Синайский кодекс (только ссылка) не считаем, если его сайт не отвечает.
Future<void> openManuscripts(BuildContext context, VerseRef at) async {
  await ManuscriptData.ensure();
  var list = manuscriptsFor(at);
  if (list.any((m) => m.key == '01' && !m.hasImg)) {
    final up = await Future.any<bool?>([checkSinaiticus(), Future.delayed(const Duration(milliseconds: 1200), () => null)]);
    if (up == false) list = list.where((m) => m.key != '01' || m.hasImg).toList();
  }
  final shown = (await withImages(list.where((m) => m.hasImg).toList())).where((m) => m.img != null).toList();
  if (!context.mounted) return;
  if (list.length == 1 && shown.length == 1) return _verseViewer(context, at, shown);
  await showSheet(context, ManuscriptsSheet(at: at));
}

// ——— строка рукописи (окно стиха и раздел) ———
Widget _row(Palette pal, {String? sign, required String name, required String sub, required VoidCallback onTap, bool off = false, bool light = false, bool image = false}) {
  final dim = off ? 0.55 : 1.0;
  return Material(
    color: tint(pal.text, pal.panel, 0.05),
    borderRadius: BorderRadius.circular(12),
    child: InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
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
            AIcon(ico(image ? LucideIcons.image : LucideIcons.externalLink), size: image ? 18 : 16, color: image ? pal.accent : pal.muted),
          ]),
        ),
      ),
    ),
  );
}

Widget _note(Palette pal) => Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Text(t('Снимки показываются с сайтов библиотек, которые их хранят. Где место стиха удалось точно найти по расшифровке листа, оно отмечено на снимке жёлтым.'), style: TextStyle(color: pal.muted, fontSize: 14.7, height: 1.5)),
    );

class ManuscriptsSheet extends ConsumerStatefulWidget {
  const ManuscriptsSheet({super.key, required this.at});
  final VerseRef at;
  @override
  ConsumerState<ManuscriptsSheet> createState() => _ManuscriptsSheetState();
}

class _ManuscriptsSheetState extends ConsumerState<ManuscriptsSheet> {
  bool _sinaiUp = true;
  late List<Manuscript> _items = manuscriptsFor(widget.at);

  @override
  void initState() {
    super.initState();
    withImages(_items).then((x) => mounted ? setState(() => _items = x) : null);
    if (_items.any((m) => m.key == '01' && !m.hasImg)) {
      checkSinaiticus().then((ok) {
        if (mounted && !ok) setState(() => _sinaiUp = false);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final pal = ref.watch(settingsProvider.select((s) => s.palette));
    final all = allNtUrl(widget.at);
    final shown = _items.where((m) => m.img != null).toList();
    return SheetScaffold(
      title: t('Рукописи'),
      subtitle: fmtRef(widget.at, full: true),
      body: SheetList(gap: 6, children: [
        if (_items.isEmpty) Empty(icon: LucideIcons.bookImage, title: t('Этого стиха нет в рукописях, снимки которых открыты.')),
        for (final m in _items)
          if (m.img != null)
            _row(pal, sign: m.sign, name: m.name, sub: '${m.when}, ${m.sub}', image: true, onTap: () => _verseViewer(context, widget.at, shown, start: shown.indexOf(m)))
          else
            () {
              final off = m.key == '01' && !_sinaiUp;
              return _row(pal, sign: m.sign, name: m.name, sub: off ? t('Сайт кодекса сейчас не отвечает') : '${m.when}, ${m.sub}', off: off, onTap: () => _open(m.url));
            }(),
        if (all != null) _row(pal, name: t('Все рукописи с этим стихом'), sub: t('Список на сайте INTF, Мюнстер'), onTap: () => _open(all), light: true),
        _note(pal),
      ]),
    );
  }
}

// ——— раздел «Рукописи»: книги и главы, где есть снимки ———

String? _sinaiticusChapter(String book, int c) {
  final n = c - 1 < synodalVerses(book).length ? synodalVerses(book)[c - 1] : 0;
  for (var v = 1; v <= n; v++) {
    final u = sinaiticusUrl(VerseRef(book, c, v));
    if (u != null) return u;
  }
  return null;
}

/// Есть ли в главе листы со снимками (Синайский-ссылка — только когда его сайт отвечает)
bool chapterHasManuscripts(String book, int c, bool sinaiUp) {
  if (_isNT(book)) {
    final docs = _docs();
    if (_runs(book).any((r) => (((docs[r[0] as int] as Map)['im'] as int?) ?? 0) > 0 && c >= (r[1] as int) && c <= (r[3] as int))) return true;
  } else if (_okChapter(_ot(book), c)) {
    return true;
  }
  return sinaiUp && _sinaiticusChapter(book, c) != null;
}

bool bookHasManuscripts(String book, bool sinaiUp) {
  final n = synodalVerses(book).length;
  for (var c = 1; c <= n; c++) {
    if (chapterHasManuscripts(book, c, sinaiUp)) return true;
  }
  return false;
}

String _span(String book, List r) {
  final b = Books.instance.formatRef(book, r[0] as int, r[1] as int);
  return r[0] == r[2] ? '$b–${r[3]}' : '$b – ${r[2]}:${r[3]}';
}

/// Рукописи главы и их листы по порядку
Future<List<Manuscript>> chapterManuscripts(String book, int c) async {
  final out = <Manuscript>[];
  if (_isNT(book)) {
    final docs = _docs();
    final byDoc = <int, (Map, Map<int, List>)>{};
    for (final r in _runs(book)) {
      if (c < (r[1] as int) || c > (r[3] as int)) continue;
      final d = docs[r[0] as int] as Map;
      final e = byDoc.putIfAbsent(d['id'] as int, () => (d, <int, List>{}));
      final page = r[5] as int;
      final was = e.$2[page];
      // одна страница бывает несколькими отрезками — подпись от первого стиха до последнего
      e.$2[page] = was == null ? [r[1], r[2], r[3], r[4]] : [was[0], was[1], r[3], r[4]];
    }
    for (final (d, pages) in byDoc.values) {
      final map = ((d['im'] as int?) ?? 0) > 0 ? await _pageImages(d['id'] as int) : const <String, dynamic>{};
      final leaves = [
        for (final MapEntry(key: page, value: r) in pages.entries)
          Leaf(img: (map['$page'] as List?)?[0] as String?, folio: ((map['$page'] as List?)?[1] as String?) ?? '', url: '$_ntvmr?docID=${d['id']}&pageID=$page', note: _span(book, r)),
      ];
      out.add(_ntDoc(d, leaves: leaves).copy(hasImg: leaves.any((l) => l.img != null), url: leaves.isEmpty ? '' : leaves.first.url));
    }
  } else {
    final o = _ot(book);
    if (_okChapter(o, c)) {
      final seen = <String, List>{};
      final n = c - 1 < synodalVerses(book).length ? synodalVerses(book)[c - 1] : 0;
      for (var v = 1; v <= n; v++) {
        final p = _leningradPage(book, c, v);
        if (p != null) seen.putIfAbsent(p[4] as String, () => p);
      }
      // где нумерация еврейская отличается (Псалтирь и др.), отрезок листа по-синодальному не подписать
      final leaves = [for (final p in seen.values) Leaf(img: _lc(p[4] as String), folio: p[4] as String, url: _lc(p[4] as String), note: o!['m'] != null ? '' : _span(book, p))];
      if (leaves.isNotEmpty) out.add(_leningrad(leaves: leaves, url: leaves.first.url));
    }
  }
  final sin = out.any((x) => x.key == '01') ? null : _sinaiticusChapter(book, c);
  if (sin != null) out.add(_sinai(sin));
  out.sort((a, b) => a.year.compareTo(b.year));
  return out;
}

Future<void> openManuscriptsBrowser(BuildContext context, WidgetRef ref, int pane) async {
  await ManuscriptData.ensure();
  if (!context.mounted) return;
  await showSheet(context, const ManuscriptsBrowser(), size: SheetSize.tall);
}

class ManuscriptsBrowser extends ConsumerStatefulWidget {
  const ManuscriptsBrowser({super.key});
  @override
  ConsumerState<ManuscriptsBrowser> createState() => _ManuscriptsBrowserState();
}

class _ManuscriptsBrowserState extends ConsumerState<ManuscriptsBrowser> {
  String? _book;
  int? _chapter;
  List<Manuscript>? _list;
  bool _sinaiUp = _sinaiLast != false;

  @override
  void initState() {
    super.initState();
    checkSinaiticus().then((ok) => mounted ? setState(() => _sinaiUp = ok) : null);
  }

  void _viewer(Manuscript m, int c) {
    final s = '${Books.instance.meta(_book!).short} $c';
    openImageViewer(context,
        at: VerseRef(_book!, c, 1),
        heading: s,
        prevLabel: t('Предыдущий лист'),
        nextLabel: t('Следующий лист'),
        items: [
          for (final l in m.leaves)
            if (l.img != null) _viewerItem(m, img: l.img!, folio: l.folio, url: l.url, note: l.note.isEmpty ? '' : t('На листе: {range}', {'range': l.note})),
        ]);
  }

  Future<void> _openChapter(int c) async {
    setState(() {
      _chapter = c;
      _list = null;
    });
    final ms = (await chapterManuscripts(_book!, c)).where((m) => m.key != '01' || m.hasImg || _sinaiUp).toList();
    if (!mounted || _chapter != c) return;
    setState(() => _list = ms);
    if (ms.length == 1 && ms.first.hasImg) _viewer(ms.first, c);
  }

  void _back() => setState(() {
        if (_chapter != null) {
          _chapter = null;
          _list = null;
        } else {
          _book = null;
        }
      });

  Widget _cell(Palette pal, {required Widget child, required bool on, required VoidCallback onTap, double height = 62, Color? color}) => Opacity(
        opacity: on ? 1 : 0.35,
        child: Material(
          // цвет раздела книг (как в окне выбора книги); у глав — цвет раздела их книги
          color: color != null ? Color.alphaBlend(color.withValues(alpha: 0.14), pal.bg) : tint(pal.text, pal.panel, 0.055),
          borderRadius: BorderRadius.circular(14),
          child: InkWell(borderRadius: BorderRadius.circular(14), onTap: on ? onTap : null, child: SizedBox(height: height, child: child)),
        ),
      );

  Color? _bookColor(String id) {
    for (final (name, color, books) in bookCategories) {
      if (books.contains(id) || (name == 'Неканонические книги' && isDcBook(id))) return Color(color);
    }
    return null;
  }

  Widget _grid(List<Widget> cells, double min) => LayoutBuilder(builder: (c, box) {
        final cols = math.max(1, ((box.maxWidth + 8) / (min + 8)).floor());
        final w = (box.maxWidth - 8 * (cols - 1)) / cols;
        return Wrap(spacing: 8, runSpacing: 8, children: [for (final x in cells) SizedBox(width: w, child: x)]);
      });

  @override
  Widget build(BuildContext context) {
    final pal = ref.watch(settingsProvider.select((s) => s.palette));
    final children = <Widget>[];
    String title = t('Рукописи');
    String sub = t('Снимки листов древних рукописей');
    if (_book == null) {
      // все книги одним списком по разделам, плашками цвета раздела — как в окне выбора книги (и в Swift)
      children.add(Text(t('Выберите книгу и главу — откроются снимки листов древних рукописей. Бледные книги и главы — без рукописей.'), style: TextStyle(color: pal.muted, fontSize: 14, height: 1.45)));
      final ids = [for (final b in Books.instance.all) b.id];
      final cats = <(String, int, List<String>)>[];
      for (final (name, color, books) in bookCategories) {
        final list = name == 'Неканонические книги' ? ids.where(isDcBook).toList() : books.where(ids.contains).toList();
        if (list.isNotEmpty) cats.add((name, color, list));
      }
      for (final (name, color, books) in cats) {
        children.add(Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(t(name), style: TextStyle(color: pal.muted, fontSize: 14, fontWeight: FontWeight.w600)),
        ));
        children.add(_grid([
          for (final id in books)
            () {
              final m = Books.instance.meta(id);
              return _cell(pal,
                  color: Color(color),
                  on: bookHasManuscripts(id, _sinaiUp),
                  onTap: () => setState(() => _book = id),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(11, 9, 11, 10),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(m.short, style: TextStyle(color: pal.text, fontSize: 16.5, fontWeight: FontWeight.w700)),
                      Text(m.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: pal.muted, fontSize: 12)),
                    ]),
                  ));
            }(),
        ], 100));
      }
    } else if (_chapter == null) {
      final m = Books.instance.meta(_book!);
      title = m.name;
      sub = t('Рукописи');
      final n = synodalVerses(_book!).length;
      children.add(_grid([
        for (var c = 1; c <= n; c++)
          () {
            final cc = c;
            return _cell(pal,
                height: 52,
                color: _bookColor(_book!),
                on: chapterHasManuscripts(_book!, cc, _sinaiUp),
                onTap: () => _openChapter(cc),
                child: Center(child: Text('$cc', style: TextStyle(color: pal.text, fontSize: 16.5, fontWeight: FontWeight.w600))));
          }(),
      ], 52));
    } else {
      title = '${Books.instance.meta(_book!).name} $_chapter';
      sub = t('Рукописи');
      final list = _list;
      if (list == null) {
        children.add(const Padding(padding: EdgeInsets.symmetric(vertical: 32), child: Center(child: Spinner(size: 24))));
      } else {
        for (final m in list) {
          final n = m.leaves.where((l) => l.img != null).length;
          final line = [m.when, m.sub, if (n > 0) t('листов: {n}', {'n': '$n'})].join(', ');
          children.add(_row(pal, sign: m.sign, name: m.name, sub: line, image: n > 0, onTap: () => n > 0 ? _viewer(m, _chapter!) : _open(m.url)));
        }
        children.add(_note(pal));
      }
    }
    return SheetScaffold(title: title, subtitle: sub, onBack: _book == null ? null : _back, body: SheetList(gap: 10, children: children));
  }
}

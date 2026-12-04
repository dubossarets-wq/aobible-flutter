// Подстрочник: порт src/core/interlinear.js веб-версии. Все слова синодального текста (RST+), под каждым — слово
// оригинала (Ветхий Завет — еврейский OSHB, Новый — греческий Робинсона — Пирпонта), сопоставленное по номерам
// Стронга; а также подстрочник Винокурова, Вульгата и Септуагинта. Оригинальные тексты ставятся сами при первом
// открытии подстрочника.
import '../../core/books.dart';
import '../../core/i18n.dart';
import '../../core/modules.dart';
import 'study_data.dart';

/// Слово разобранного стиха: kind w (слово) или t (текст между словами)
class Tok {
  Tok(this.isWord, this.text, {this.strongs = const [], this.morph = const [], this.orig, this.italic = false});
  final bool isWord;
  final String text;
  final List<String> strongs;
  final List<String> morph;
  final String? orig;
  final bool italic;
}

final _wordRe = RegExp(r"[\p{L}\p{M}]+(?:[-’'][\p{L}\p{M}]+)*", unicode: true);
final _ws = RegExp(r'\s+');

/// Разбор стиха на слова и промежутки (порт tokenize из verseMarkup.js):
/// {слово|номера Стронга|морфология|слово оригинала (в подстрочнике)}, ‹добавленное›
List<Tok> tokenize(String text) {
  final out = <Tok>[];
  var italic = false;
  void plain(String s) {
    var last = 0;
    for (final m in _wordRe.allMatches(s)) {
      if (m.start > last) out.add(Tok(false, s.substring(last, m.start), italic: italic));
      out.add(Tok(true, m.group(0)!, italic: italic));
      last = m.end;
    }
    if (last < s.length) out.add(Tok(false, s.substring(last), italic: italic));
  }

  var i = 0;
  while (i < text.length) {
    final ch = text[i];
    if (ch == '‹') {
      italic = true;
      i++;
    } else if (ch == '›') {
      italic = false;
      i++;
    } else if (ch == '{') {
      final end = text.indexOf('}', i);
      if (end < 0) {
        plain(text.substring(i));
        break;
      }
      final p = text.substring(i + 1, end).split('|');
      final strongs = (p.length > 1 ? p[1] : '').split(_ws).where((s) => s.isNotEmpty).toList();
      final morph = (p.length > 2 ? p[2] : '').split(_ws).where((s) => s.isNotEmpty).toList();
      final o = p.length > 3 ? p[3] : '';
      if (strongs.isNotEmpty) {
        out.add(Tok(true, p[0], strongs: strongs, morph: morph, orig: o.isEmpty ? null : o, italic: italic));
      } else {
        plain(p[0]);
      }
      i = end + 1;
    } else {
      var j = i;
      while (j < text.length && !'‹›{'.contains(text[j])) {
        j++;
      }
      plain(text.substring(i, j));
      i = j;
    }
  }
  return out;
}

String plainOf(String raw) => raw.replaceAllMapped(RegExp(r'\{([^|}]*)\|[^}]*\}'), (m) => m.group(1)!).replaceAll('‹', '').replaceAll('›', '');

String? strongNum(String? s) {
  final m = RegExp(r'^([HG])0*(\d+)([a-z]?)$', caseSensitive: false).firstMatch(s ?? '');
  return m == null ? s : '${m.group(1)!.toUpperCase()}${m.group(2)}';
}

String? originalFor(String book) => switch (Books.instance.meta(book).testament) { 'OT' => 'oshb', 'NT' => 'byz-rp2018', _ => null };

// В греческом тексте у всех форм глагола один номер, а в RST+ у отдельных форм свои (ἦν «было» — G2258 и т.п.)
const _same = [
  ['G1510', 'G2258', 'G2071', 'G2070', 'G2075', 'G2076', 'G2468', 'G5600', 'G1488', 'G1526', 'G2277'], // быть
  ['G3004', 'G2036', 'G2046', 'G4483'], // говорить, сказать
  ['G3708', 'G1492', 'G3700'], // видеть
  ['G2068', 'G5315'], // есть
  ['G5143', 'G1408'], // бежать
];
final _aliases = {for (final g in _same) for (final n in g) n: g};

// Служебные слова без отдельного перевода: греческий артикль и еврейская частица прямого дополнения
const _silent = {'G3588', 'H853'};

final _cantillation = RegExp('[֑-ֽ֯׀]');

class OWord {
  OWord(this.text, this.num, this.strongs, this.morph);
  final String text;
  final String? num;
  final List<String>? strongs;
  final String? morph;
  final List<String> gloss = [];
}

/// Слово русского стиха с его оригиналом
class RuWord {
  RuWord({required this.text, this.after = '', this.orig = '', this.origMorph, this.num, this.strongs, this.morph, this.italic = false});
  final String text;
  String after;
  final String orig;
  final String? origMorph;
  final String? num;
  final List<String>? strongs;
  final String? morph;
  final bool italic;
}

/// Слово подстрочника: оригинал, перевод/значение под ним и номер Стронга
class IlWord {
  IlWord({required this.text, this.gloss = '', this.num, this.strongs, this.morph, this.guess = false, this.lemma = ''});
  final String text;
  final String gloss;
  final String? num;
  final List<String>? strongs;
  final String? morph;
  final bool guess; // значение по словарю, а не перевод стиха — показывается бледнее
  final String lemma;
}

InstalledModule? _taggedRu() {
  final bibles = ModuleStore.instance.bibles;
  return bibles.where((m) => m.id == 'rst-plus').firstOrNull ??
      bibles.where((m) => m.features['strongs'] == true && m.language == 'ru' && m.features['interlinear'] != true).firstOrNull;
}

/// Модуль с размеченным русским текстом, по которому строится сопоставление
String? interlinearRuModule() => _taggedRu()?.id;

// Сопоставление слов стиха по номерам Стронга — одно на оба порядка: ru — все слова синодального текста с их
// оригиналом, orig — все слова оригинала с русским переводом.
({List<RuWord> ru, List<OWord> orig})? alignVerse(VerseRef ref) {
  final id = originalFor(ref.book);
  if (id == null || !StudyData.isInstalled(id)) return null;
  final tagged = _taggedRu();
  final orig = StudyData.verse(id, ref);
  final ru = tagged == null ? null : StudyData.verse(tagged.id, ref);
  final origWords = <OWord>[];
  final queues = <String, List<OWord>>{};
  for (final t in tokenize(orig ?? '')) {
    if (!t.isWord) continue;
    final k = t.strongs.isNotEmpty ? strongNum(t.strongs.first) : null;
    final w = OWord(t.text.replaceAll(_cantillation, ''), k, t.strongs.isEmpty ? null : t.strongs, t.morph.isEmpty ? null : t.morph.first);
    origWords.add(w);
    if (k != null) (queues[k] ??= []).add(w);
  }
  if (ru == null) return (ru: <RuWord>[], orig: origWords);
  final last = <String, OWord>{};
  OWord? take(String k) {
    for (final n in _aliases[k] ?? [k]) {
      final q = queues[n];
      if (q != null && q.isNotEmpty) {
        final w = q.removeAt(0);
        last[k] = w;
        return w;
      }
    }
    return null;
  }

  final out = <RuWord>[];
  String? prevKey;
  OWord? prevOrig; // оригинал предыдущего русского слова — для «будет говорить» (два слова на одно)
  var gap = false; // между словами был знак препинания
  var before = ''; // открывающие кавычки и скобки — к следующему слову
  final openRe = RegExp(r'^(.*?)([«(„“‘\[]*)$', dotAll: true);
  for (final t in tokenize(ru)) {
    if (!t.isWord) {
      final txt = t.text.trim();
      if (txt.isNotEmpty) {
        gap = true;
        final m = openRe.firstMatch(txt)!;
        final close = m.group(1)!, open = m.group(2)!;
        if (close.isNotEmpty && out.isNotEmpty) {
          out.last.after += close;
        } else if (close.isNotEmpty) {
          before += close;
        }
        before += open;
      }
      continue;
    }
    final k = t.strongs.isNotEmpty ? strongNum(t.strongs.first) : null;
    OWord? o;
    if (k != null && k == prevKey && !gap) {
      prevOrig?.gloss.add(t.text);
    } else if (k != null) {
      final fresh = take(k);
      fresh?.gloss.add(t.text);
      o = fresh ?? last[k];
      prevOrig = fresh;
    }
    for (final extra in t.strongs.skip(1)) {
      take(strongNum(extra)!);
    }
    out.add(RuWord(
      text: before + t.text,
      orig: o?.text ?? '',
      origMorph: o?.morph,
      num: o != null ? k : null,
      strongs: t.strongs.isEmpty ? null : t.strongs,
      morph: t.morph.isEmpty ? null : t.morph.first,
      italic: t.italic,
    ));
    prevKey = k;
    gap = false;
    before = '';
  }
  return (ru: out, orig: origWords);
}

/// Подстрочник в порядке синодального текста: все русские слова, под каждым — оригинал (если есть)
List<RuWord>? ruInterlinear(VerseRef ref) => alignVerse(ref)?.ru;

/// Подстрочник в порядке оригинала (Ветхий Завет — справа налево): под каждым словом — как оно передано
/// в синодальном стихе; если в стихе его нет — обычный перевод из «Симфонии RST+» (guess — показывается бледнее)
List<IlWord>? origInterlinear(VerseRef ref) {
  final a = alignVerse(ref);
  if (a == null) return null;
  final needSym = a.orig.any((w) => w.gloss.isEmpty) && StudyData.isInstalled('rst-symphony');
  return [
    for (final w in a.orig)
      () {
        var gloss = w.gloss.join(' ');
        var guess = false;
        if (gloss.isEmpty && w.num != null && !_silent.contains(w.num) && !_aliases.containsKey(w.num) && needSym) {
          final r = StudyData.dictGet('rst-symphony', w.num!)?['renderings'];
          if (r is List && r.isNotEmpty) gloss = ((r.first as List).first).toString();
          guess = gloss.isNotEmpty;
        }
        return IlWord(text: w.text, gloss: gloss, num: w.num, strongs: w.strongs, morph: w.morph, guess: guess);
      }(),
  ];
}

typedef Progress = void Function(double p, String label);

/// Ставит модуль из каталога, если его ещё нет; false — модуля нет и в каталоге
Future<bool> ensureModule(String id, [Progress? onProgress]) async {
  if (StudyData.isInstalled(id)) return true;
  final entry = (await ModuleStore.instance.catalog()).where((c) => c.id == id).firstOrNull;
  if (entry == null) return false;
  await ModuleStore.instance.install(entry, onProgress: onProgress);
  return true;
}

/// Ставит оригинальный текст, если его ещё нет
Future<String?> ensureOriginal(String book, [Progress? onProgress]) async {
  final id = originalFor(book);
  if (id == null) return null;
  if (!await ensureModule(id, onProgress)) throw Exception(t('Оригинальный текст пока недоступен.'));
  return id;
}

/// Подстрочник А. Винокурова (вкладка Нового Завета; книги Ветхого Завета того же модуля — во вкладке Септуагинты):
/// под каждым греческим словом — русское слово Винокурова. Модуль ставится сам при первом открытии вкладки.
const vinModule = 'vin-interlinear';

Future<List<IlWord>?> vinInterlinear(VerseRef ref, [Progress? onProgress]) async {
  if (!isNt(ref.book)) return null;
  if (!await ensureModule(vinModule, onProgress)) return null;
  final raw = StudyData.verse(vinModule, ref);
  return raw == null ? [] : _vinWords(raw);
}

/// Слова подстрочника как у Винокурова: {русское|номер Стронга|разбор|греческое}. Свой разбор, а не tokenize():
/// у части слов Ветхого Завета номера Стронга нет
final _vinWord = RegExp(r'\{([^|{}]*)\|([^|{}]*)\|[^|{}]*\|([^{}]*)\}');

List<IlWord> _vinWords(String raw) => [
      for (final m in _vinWord.allMatches(raw))
        () {
          final strongs = m[2]!.split(' ').where((s) => s.isNotEmpty).toList();
          return IlWord(text: m[3]!, gloss: m[1] == '·' ? '' : m[1]!, num: strongs.isEmpty ? null : strongNum(strongs.first), strongs: strongs.isEmpty ? null : strongs);
        }(),
    ];

/// Подстрочник по латинской Вульгате (Климентина): слова в порядке Вульгаты, у каждого — начальная форма
/// и краткое значение по словарю. Слово в модуле: «форма|лемма|значение»; пробелы в значении записаны «_».
const vulgModule = 'vulg-interlinear';

Future<List<IlWord>> vulgInterlinear(VerseRef ref, [Progress? onProgress]) async {
  if (!await ensureModule(vulgModule, onProgress)) throw Exception(t('Подстрочник к Вульгате пока недоступен.'));
  final raw = StudyData.verse(vulgModule, ref);
  if (raw == null) return [];
  return [
    for (final cell in raw.split(' ').where((c) => c.isNotEmpty))
      () {
        final p = cell.split('|');
        return IlWord(text: p[0], lemma: p.length > 1 ? p[1] : '', gloss: (p.length > 2 ? p[2] : '').replaceAll('_', ' '), guess: true);
      }(),
  ];
}

/// Книги Ветхого Завета, для которых в модуле Винокурова есть подстрочный перевод
const vinOtBooks = {'Gen', 'Exod', 'Lev', 'Num', 'Deut', 'Ruth', 'Ezra', 'Tob', 'Jdt', 'Esth', 'Eccl', 'Song', 'Isa', 'Lam', 'EpJer', 'Bar', 'Dan', 'Hos', 'Joel', 'Amos', 'Obad', 'Jonah', 'Mic', 'Nah', 'Hab', 'Zeph', 'Hag', 'Zech', 'Mal'};

/// Подстрочник Винокурова для Ветхого Завета: ставит модуль или обновляет прежний (в нём был только Новый Завет).
/// Нет сети — не беда: останутся значения по словарю
Future<void> ensureVinOt(VerseRef ref, [Progress? onProgress]) async {
  if (!vinOtBooks.contains(ref.book)) return;
  try {
    final installed = ModuleStore.instance.allInstalled.where((m) => m.id == vinModule).firstOrNull;
    if (installed != null && StudyData.verse(vinModule, ref) != null) return;
    final entry = (await ModuleStore.instance.catalog()).where((c) => c.id == vinModule).firstOrNull;
    if (entry == null) return;
    if (installed != null && (entry.version.isEmpty || entry.version == installed.meta['catalogVersion']?.toString())) return;
    await ModuleStore.instance.install(entry, onProgress: onProgress);
  } catch (_) {}
}

/// Стих Ветхого Завета из модуля Винокурова — его слова как есть (греческий текст Ральфса); null — перевода нет
List<IlWord>? _vinOtVerse(VerseRef ref) {
  if (!vinOtBooks.contains(ref.book) || !StudyData.isInstalled(vinModule)) return null;
  final raw = StudyData.verse(vinModule, ref);
  final words = raw == null ? const <IlWord>[] : _vinWords(raw);
  return words.isEmpty ? null : words;
}

/// Подстрочник Ветхого Завета по Септуагинте (издание Свита): греческие слова в порядке LXX, под каждым — значение
/// по номеру Стронга — только из вариантов перевода этого номера в синодальном Новом Завете («Симфония RST+»,
/// основные — не реже 10 % от самого частого): вариант, что стоит в синодальном стихе (сохраняет форму), иначе — самый
/// частый; нет «Симфонии» — начало статьи русского словаря Стронга. Чужие слова стиха (похожие или «по месту») словам
/// с номером не подставляются. Это значение по словарю, а не перевод Септуагинты, поэтому оно всегда бледное (guess).
const lxxModule = 'lxx-swete';
const _synodal = ['rst-plus', 'rst', 'rst-dc'];

String _ru(String s) => s.toLowerCase().replaceAll('ё', 'е');

Future<List<IlWord>?> lxxInterlinear(VerseRef ref, [Progress? onProgress]) async {
  if (isNt(ref.book)) return null;
  // Свит нужен всегда: по нему идут стрелки «соседний стих» и стихи, которых нет у Винокурова
  if (!await ensureModule(lxxModule, onProgress)) throw Exception(t('Оригинальный текст пока недоступен.'));
  await ensureVinOt(ref, onProgress);
  final vin = _vinOtVerse(ref);
  if (vin != null) return vin;
  final raw = StudyData.verse(lxxModule, ref);
  if (raw == null) return [];
  final words = [
    for (final tk in tokenize(raw))
      if (tk.isWord) (text: tk.text, num: tk.strongs.isNotEmpty ? strongNum(tk.strongs.first) : null, strongs: tk.strongs.isEmpty ? null : tk.strongs),
  ];
  final glosses = List<String>.filled(words.length, '');
  if (words.any((w) => w.num != null)) {
    // Слова синодального стиха — из первого установленного синодального текста, где этот стих есть
    var synText = '';
    for (final id in _synodal) {
      final v = StudyData.isInstalled(id) ? StudyData.verse(id, ref) : null;
      if (v != null && v.isNotEmpty) {
        synText = v;
        break;
      }
    }
    final syn = [
      for (final tk in tokenize(plainOf(synText)))
        if (tk.isWord) (text: tk.text, key: _ru(tk.text), used: [false]), // по одному слову (в RST+ метка бывает на фразе)
    ];
    final hasSym = StudyData.isInstalled('rst-symphony');
    final hasDict = StudyData.isInstalled('strongs-ru-greek');
    // слова без номера Стронга (имена, «ἀκατασκεύαστος»): значение — из «Лемм Септуагинты» (номера L…, G6000+)
    if (StudyData.isInstalled('lxx-lemmas')) {
      for (var i = 0; i < words.length; i++) {
        final n = words[i].num;
        if (n == null) continue;
        final d = (StudyData.dictGet('lxx-lemmas', n)?['definition'] ?? '').toString();
        if (d.isNotEmpty) glosses[i] = d;
      }
    }
    final optCache = <String, List<String>>{};
    List<String> options(String sn) => optCache[sn] ??= () {
          final all = <List<dynamic>>[];
          if (hasSym) {
            for (final n in _aliases[sn] ?? [sn]) {
              final r = StudyData.dictGet('rst-symphony', n)?['renderings'];
              if (r is List) all.addAll(r.cast<List>());
            }
          }
          final order = {for (final (i, x) in all.indexed) x: i};
          all.sort((a, b) => (b[1] as num) != (a[1] as num) ? (b[1] as num).compareTo(a[1] as num) : order[a]!.compareTo(order[b]!));
          // только основные варианты перевода: не реже 10 % от самого частого (у γάρ — «ибо», а редкое «что» отбрасывается)
          final top = all.isEmpty ? 0 : (all.first[1] as num);
          return [
            for (final x in all)
              if ((top <= 0 || (x[1] as num) >= top * 0.1) && _ru((x[0] as String).replaceAll(RegExp(r'[^\p{L}\s-]', unicode: true), '').trim()).isNotEmpty) _ru((x[0] as String).replaceAll(RegExp(r'[^\p{L}\s-]', unicode: true), '').trim()),
          ];
        }();
    // какое слово синодального стиха стоит за словом Септуагинты (для привязки соседних слов без номера)
    final matched = List<int?>.filled(words.length, null);
    void pick(int wi, bool Function(String, String) same) {
      for (final o in options(words[wi].num!)) {
        final si = syn.indexWhere((x) => !x.used[0] && same(o, x.key));
        if (si >= 0) {
          syn[si].used[0] = true;
          matched[wi] = si;
          glosses[wi] = syn[si].text;
          return;
        }
      }
    }

    final todo = [for (var i = 0; i < words.length; i++) if (words[i].num != null && !_silent.contains(words[i].num)) i];
    for (final i in todo) {
      pick(i, (a, b) => a == b);
    }
    // слово с номером Стронга переводится только по своему номеру: вариант из «Симфонии», который стоит в синодальном
    // стихе, а нет его — самый частый вариант (ниже). Похожие слова и слова «по месту» ему не подставляются.
    // Слова без номера Стронга (имена, «ἀκατασκεύαστος») — по оставшимся словам синодального
    // стиха между уже сопоставленными соседями: сколько слов без перевода, столько же свободных слов — по порядку
    // пропускаются артикли, слова со значением из «Лемм Септуагинты» и все слова с номером Стронга
    bool silentAt(int i) => _silent.contains(words[i].num) || (matched[i] == null && (glosses[i].isNotEmpty || words[i].num != null));
    var gi = 0;
    while (gi < words.length) {
      if (matched[gi] != null || silentAt(gi)) {
        gi++;
        continue;
      }
      var gj = gi;
      final run = <int>[];
      while (gj < words.length && (matched[gj] == null || silentAt(gj))) {
        if (!silentAt(gj)) run.add(gj);
        gj++;
      }
      var lo = -1;
      for (var k = gi - 1; k >= 0; k--) {
        if (matched[k] != null) {
          lo = matched[k]!;
          break;
        }
      }
      var hi = syn.length;
      for (var k = gj; k < words.length; k++) {
        if (matched[k] != null) {
          hi = matched[k]!;
          break;
        }
      }
      final free = [for (var k = lo + 1; k < hi; k++) if (!syn[k].used[0]) k];
      if (free.length == run.length) {
        for (final (k, wi) in run.indexed) {
          syn[free[k]].used[0] = true;
          matched[wi] = free[k];
          glosses[wi] = syn[free[k]].text;
        }
      }
      gi = gj;
    }
    for (final i in todo) {
      if (glosses[i].isNotEmpty) continue;
      final first = options(words[i].num!).firstOrNull;
      final def = hasDict ? (StudyData.dictGet('strongs-ru-greek', words[i].num!)?['definition'] ?? '').toString() : '';
      glosses[i] = first ?? def.split(RegExp(r'[,;(]')).first.trim();
    }
  }
  return [for (var i = 0; i < words.length; i++) IlWord(text: words[i].text, gloss: glosses[i], num: words[i].num, strongs: words[i].strongs, guess: true)];
}

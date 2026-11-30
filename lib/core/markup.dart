// Разметка стиха (формат aob-module, docs/MODULE_SCHEMA.md веб-версии):
//   {текст|H7225}            — слово с номером Стронга
//   {текст|H1254 H853|TH8804} — несколько номеров и морфология
//   {текст|G976|N-NSF|βίβλος}  — в подстрочнике четвёртое поле: слово оригинала
//   ‹текст›                  — слова, добавленные переводчиками (курсив)
// Разбор — один проход регулярным выражением; результат кэшируется на уровне главы (см. bible_db.dart).

class Token {
  const Token(this.text, {this.strongs = const [], this.morph = const [], this.italic = false, this.orig});
  final String text;
  final String? orig; // слово оригинала (подстрочник)
  final List<String> strongs;
  final List<String> morph;
  final bool italic;
  bool get tagged => strongs.isNotEmpty;
}

final _re = RegExp(r'\{([^|}]*)\|([^|}]*)(?:\|([^|}]*))?(?:\|([^}]*))?\}|‹([^›]*)›');

List<Token> parseVerse(String raw) {
  final out = <Token>[];
  var pos = 0;
  for (final m in _re.allMatches(raw)) {
    if (m.start > pos) out.add(Token(raw.substring(pos, m.start)));
    if (m.group(5) != null) {
      // внутри курсива бывают слова с номерами Стронга (RST+: ‹{во|G1223}›) — разбираем и их
      for (final t in parseVerse(m.group(5)!)) {
        out.add(Token(t.text, strongs: t.strongs, morph: t.morph, orig: t.orig, italic: true));
      }
    } else {
      final orig = m.group(4);
      out.add(Token(
        m.group(1)!,
        strongs: m.group(2)!.split(' ').where((s) => s.isNotEmpty).toList(),
        morph: (m.group(3) ?? '').split(' ').where((s) => s.isNotEmpty).toList(),
        orig: orig == null || orig.isEmpty ? null : orig,
      ));
    }
    pos = m.end;
  }
  if (pos < raw.length) out.add(Token(raw.substring(pos)));
  return out;
}

/// Подстрочник к Вульгате: слова записаны «форма|лемма|значение» через пробел (пробелы в значении — «_»)
const vulgIlModule = 'vulg-interlinear';

/// Стих Вульгаты с подстрочником — в разметку остальных подстрочников: {значение||лемма|латинское слово}.
/// Тогда читалка показывает его столбиками с переключателями «Перевод / Оригинал / Лемма»
String vulgMarkup(String raw) {
  if (raw.contains('{')) return raw;
  return raw.split(' ').where((c) => c.isNotEmpty).map((cell) {
    final p = cell.split('|').map((s) => s.replaceAll('}', '')).toList();
    final form = p[0];
    if (form.isEmpty) return cell;
    final lemma = p.length > 1 ? p[1].replaceAll(' ', '') : '';
    final gloss = (p.length > 2 ? p[2] : '').replaceAll('_', ' ').trim();
    return '{${gloss.isEmpty ? '·' : gloss}||$lemma|$form}';
  }).join(' ');
}

/// Текст стиха модуля для показа: у Вульгаты с подстрочником — в разметку подстрочника
String moduleVerseText(String moduleId, String raw) => moduleId == vulgIlModule ? vulgMarkup(raw) : raw;

/// Текст без разметки — для поиска, копирования и «Поделиться»
String plainText(String raw) => raw.replaceAllMapped(_re, (m) => m.group(5) != null ? plainText(m.group(5)!) : m.group(1)!);

/// Слово стиха — то, на что можно нажать (tokenize/wordAt в веб-версии): слово с номером Стронга — целиком,
/// в обычном тексте — каждое слово отдельно. start/end — границы внутри текста фрагмента token.
class Word {
  const Word(this.token, this.start, this.end);
  final int token; // номер фрагмента в parseVerse()
  final int start;
  final int end;
}

final _wordRe = RegExp(r"[\p{L}\p{M}]+(?:[-’'][\p{L}\p{M}]+)*", unicode: true);

/// Слова стиха по порядку; индекс в списке — номер слова (data-i в веб-версии), по нему «Часть стиха» и любимые части
List<Word> wordsOf(List<Token> tokens) {
  final out = <Word>[];
  for (var i = 0; i < tokens.length; i++) {
    final tk = tokens[i];
    if (tk.tagged) {
      out.add(Word(i, 0, tk.text.length));
    } else {
      for (final m in _wordRe.allMatches(tk.text)) {
        out.add(Word(i, m.start, m.end));
      }
    }
  }
  return out;
}

/// Текст части стиха: от первого до последнего выбранного слова (знаки между ними сохраняются), пробелы сжаты
String partText(List<Token> tokens, List<Word> words, int from, int to) {
  if (words.isEmpty) return '';
  final a = words[from.clamp(0, words.length - 1)], z = words[to.clamp(0, words.length - 1)];
  final first = a.token < z.token || (a.token == z.token && a.start <= z.start) ? a : z;
  final last = identical(first, a) ? z : a;
  final b = StringBuffer();
  for (var i = first.token; i <= last.token; i++) {
    final t = tokens[i].text;
    b.write(t.substring(i == first.token ? first.start : 0, i == last.token ? last.end : t.length));
  }
  return b.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
}

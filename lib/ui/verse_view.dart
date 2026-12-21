// Строка ленты: заголовок главы, заголовок раздела, стих или абзац стихов (режимы «Сплошной» и «Как книга»).
// Размеры — как в веб-версии: 19 px, интервал 1.45, номер стиха 0,6 em над строкой, заголовок главы 2,1 em, раздела 0,8 em.
// Стих: нажатие на слово → Hub.onWordTap (словарь; ждёт паузу двойного касания, как в tapState.js), двойное касание →
// Hub.onVerseDoubleTap, номер Стронга → Hub.openStrong, долгое нажатие или нажатие на номер — выделение,
// отметки (закладки, цвета, заметки, пометки толкований…) — от функций через Hub.verseDecorators.
// Подложки (слово под выборкой, найденное слово, мигание стиха, любимые части, выбор части стиха) рисуются
// под текстом по границам строк — одной цельной плашкой, как partShape.js.
import 'dart:async';
import 'part_plate.dart';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../core/bible.dart';
import '../core/books.dart';
import '../core/i18n.dart';
import '../core/markup.dart';
import '../core/modules.dart' show ModuleStore;
import '../core/settings.dart';
import '../features/hub.dart';
import '../features/shell/colors.dart' show headingColor, strongColor;
import '../features/shell/fonts.dart' show readerTextStyle, textAlignOf;
import '../features/shell/tour_targets.dart' show tourResolvers, findElement, rectOfElement;
import 'kit.dart';
import 'ios_style.dart';
import '../core/rtl.dart';

/// Пауза двойного касания (DOUBLE_TAP_MS в tapState.js)
const kDoubleTapMs = 350;

/// Подсветка стиха после перехода: две секунды полным цветом и плавное затухание 0,2 с
const kFlashMs = 2200;

/// Цвет сердечка (--love)
const _love = Color(0xffd9475e);

/// Режимы «Сплошной» и «Как книга»: стихи идут абзацем
bool isContinuous(Settings s) => s.get<bool>('continuousVerses') || s.get<bool>('bookMode');

/// Отметка последнего перехода для стиха: мигание и подсветка найденного слова
class VerseMark {
  const VerseMark({required this.ref, this.query, this.fade = false, this.flash = false, this.stamp = 0});
  final VerseRef ref;
  final String? query; // слово из поиска (null — только мигание)
  final bool fade; // подсветка гаснет
  final bool flash;
  final int stamp;
}

/// Геометрия построенного блока стихов (абзац или стих): отступы в пикселях от верха блока.
/// Нужна, чтобы встать на стих внутри абзаца и вести вторую панель по стихам.
abstract class BlockHandle {
  double? verseTop(int verse);
  double? verseBottom(int verse);
  int? verseAtY(double y);
}

final _handles = <int, Map<int, BlockHandle>>{};

/// Блок строки row панели pane, если он сейчас построен
BlockHandle? blockHandle(int pane, int row) => _handles[pane]?[row];

// Двойное касание: два нажатия на один стих быстрее 350 мс
({String key, int at})? _lastTap;
bool _isDoubleTap(String key) {
  final now = DateTime.now().millisecondsSinceEpoch;
  final hit = _lastTap != null && _lastTap!.key == key && now - _lastTap!.at < kDoubleTapMs;
  _lastTap = hit ? null : (key: key, at: now);
  return hit;
}

// Мигание показываем один раз на переход (блок может пересоздаться при прокрутке)
final _flashed = <int, int>{};

class VerseView extends ConsumerWidget {
  const VerseView({super.key, required this.item, required this.book, required this.settings, required this.pane, required this.moduleId, this.para, this.row = 0, this.mark});
  final ReaderItem item;
  final List<ReaderItem>? para; // абзац стихов (режимы «Сплошной» и «Как книга»)
  final int row; // номер строки списка (для BlockHandle)
  final VerseMark? mark;
  final String book;
  final Settings settings;
  final int pane;
  final String moduleId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = settings.palette;
    final fs = settings.d('fontSize');
    final bookMode = settings.get<bool>('bookMode');
    switch (item.kind) {
      case ItemKind.chapter:
        // .book-title: 0,9 em, серый; .chapter-title: 2,1 em, 800, межстрочный 1,1, отступы .55em/.3em
        // «Как книга»: 0,7 от размера, по центру, отступы 1,4 / .6 em
        final cs = fs * settings.d('chapterTitleSize') * (bookMode ? 0.7 : 1);
        final title = Padding(
          padding: bookMode ? EdgeInsets.only(top: cs * 1.4, bottom: cs * 0.6) : EdgeInsets.only(top: cs * 0.55, bottom: cs * 0.3),
          child: SizedBox(
            width: double.infinity,
            child: Text(book == 'Ps' ? t('Псалом {n}', {'n': '${item.chapter}'}) : t('Глава {n}', {'n': '${item.chapter}'}),
                textAlign: bookMode ? TextAlign.center : TextAlign.start,
                style: readerTextStyle(settings, size: cs, weight: 800).copyWith(color: pal.text, height: 1.1, letterSpacing: -cs * 0.01)),
          ),
        );
        // введения из комментариев: к книге — над названием книги, к главе — над «Глава N»
        final intro = Hub.chapterIntro;
        final bookIntro = item.chapter == 1 && intro != null ? intro(context, ref, pane, moduleId, book, 1, bookLevel: true) : null;
        final chapIntro = intro?.call(context, ref, pane, moduleId, book, item.chapter, bookLevel: false);
        if (item.chapter != 1 && chapIntro == null) return title;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          if (bookIntro != null) Padding(padding: EdgeInsets.only(top: fs * 0.9 * 1.4), child: bookIntro), // отступ — как у названия книги
          if (item.chapter == 1)
            Padding(
              padding: EdgeInsets.only(top: bookIntro != null ? fs * 0.5 : fs * 0.9 * 1.4),
              child: Text(Books.instance.meta(book).name, style: readerTextStyle(settings, size: fs * 0.9, weight: 600).copyWith(color: pal.muted)),
            ),
          if (chapIntro != null) Padding(padding: EdgeInsets.only(top: fs * 0.6), child: chapIntro),
          title,
        ]);
      case ItemKind.heading:
        if (!settings.get<bool>('showHeadings')) return const SizedBox.shrink();
        // .section-title: 0,8 em, 650, цвет акцента (или свой), отступы 1.1em / .35em («Как книга» — сверху 1,4 em)
        final hs = fs * settings.d('headingSize');
        return Padding(
          padding: EdgeInsets.only(top: hs * (bookMode ? 1.4 : 1.1), bottom: hs * 0.35),
          child: SizedBox(
            width: double.infinity,
            child: Text(item.text, style: readerTextStyle(settings, size: hs, weight: 650).copyWith(color: headingColor(settings), height: 1.3, letterSpacing: hs * 0.01)),
          ),
        );
      case ItemKind.verse:
        return _Block(view: this);
    }
  }
}

// Стих внутри блока: где он в тексте абзаца
class _VR {
  _VR(this.item, this.start);
  final ReaderItem item;
  final int start;
  int end = 0;
  int numberStart = 0;
  int numberEnd = 0; // номер стиха и значки до текста
  final List<(int, int)> words = []; // по номерам слов: начало и конец в тексте абзаца
  final List<int> wordToken = [];
  final List<(int, int, String)> strongs = []; // номера Стронга: начало, конец, номер
  VerseRef ref(String book) => VerseRef(book, item.chapter, item.verse);
}

// Часть блока: стихи подряд до строки действий под стихом (строка действий разрывает абзац, как в вебе)
// Есть ли в отрезке стихи — отдельной функцией без встраивания: проверка «seg != null && seg.vrs…» внутри цикла
// сборки стихов попадала под ошибку компилятора Dart (см. _assemble)
@pragma('vm:never-inline')
bool _segHasVerses(_Seg? s) => s != null && s.vrs.isNotEmpty;

class _Seg {
  _Seg(this.key);
  final GlobalKey key;
  final List<_VR> vrs = [];
  TextSpan span = const TextSpan();
  List<Widget> after = const [];
  List<Widget> before = const [];
  final List<_Plate> plates = [];
  Color? bg; // только для одного стиха: фон и выделение рамкой
  bool selected = false;
}

// --- Цели подсветки «Инструкции» (tours.js: target) — по блокам первой панели, что сейчас на экране --------------

bool _tourReady = false;

Rect? _rectOf(BuildContext? c) {
  final ro = c?.findRenderObject();
  if (ro is! RenderBox || !ro.attached || !ro.hasSize) return null;
  return ro.localToGlobal(Offset.zero) & ro.size;
}

/// Блоки первой панели, видимые на экране, сверху вниз
List<(_BlockState, Rect)> _visibleBlocks() {
  final out = <(_BlockState, Rect)>[];
  for (final h in (_handles[0] ?? const {}).values) {
    if (h is! _BlockState || !h.mounted) continue;
    final b = h;
    final r = _rectOf(b._blockKey.currentContext);
    if (r != null && r.bottom > 80 && r.height > 0) out.add((b, r));
  }
  out.sort((a, b) => a.$2.top.compareTo(b.$2.top));
  return out;
}

void _registerTourTargets() {
  if (_tourReady) return;
  _tourReady = true;
  // первый видимый стих
  tourResolvers['verse'] = () {
    for (final (b, r) in _visibleBlocks()) {
      if (b._verses.any((it) => it.kind == ItemKind.verse)) return r;
    }
    return null;
  };
  // первое слово первого видимого стиха
  tourResolvers['word'] = () {
    for (final (b, _) in _visibleBlocks()) {
      for (final k in b._keys) {
        final ro = k.currentContext?.findRenderObject();
        RenderParagraph? para;
        if (ro is RenderParagraph) {
          para = ro;
        } else {
          void find(RenderObject o) {
            if (para != null) return;
            if (o is RenderParagraph) {
              para = o;
              return;
            }
            o.visitChildren(find);
          }

          if (ro != null) find(ro);
        }
        final pr = para;
        if (pr == null || !pr.attached) continue;
        final text = pr.text.toPlainText(includeSemanticsLabels: false, includePlaceholders: true);
        final m = RegExp(r'\p{L}+', unicode: true).firstMatch(text);
        if (m == null) continue;
        final boxes = pr.getBoxesForSelection(TextSelection(baseOffset: m.start, extentOffset: m.end));
        if (boxes.isEmpty) continue;
        var rect = boxes.first.toRect();
        for (final x in boxes.skip(1)) {
          rect = rect.expandToInclude(x.toRect());
        }
        return pr.localToGlobal(rect.topLeft) & rect.size;
      }
    }
    return null;
  };
  // кнопка числа параллельных мест [⇅ n]
  tourResolvers['xref'] = () {
    final e = findElement((e) => e.widget is Text && ((e.widget as Text).data?.startsWith('[⇅') ?? false));
    return rectOfElement(e);
  };
  // строка действий под выделенным стихом
  tourResolvers['sel-inline'] = () {
    for (final (b, r) in _visibleBlocks()) {
      if (!b._segs.any((x) => x.after.isNotEmpty)) continue;
      final last = _rectOf(b._keys.isEmpty ? null : b._keys.last.currentContext);
      return last == null ? r : Rect.fromLTRB(r.left, last.bottom, r.right, r.bottom);
    }
    return null;
  };
}

class _Block extends ConsumerStatefulWidget {
  const _Block({required this.view});
  final VerseView view;
  @override
  ConsumerState<_Block> createState() => _BlockState();
}

class _BlockState extends ConsumerState<_Block> with SingleTickerProviderStateMixin implements BlockHandle {
  final _keys = <GlobalKey>[];
  final _blockKey = GlobalKey();
  List<_Seg> _segs = [];
  late final AnimationController _flash = AnimationController(vsync: this, duration: const Duration(milliseconds: kFlashMs));
  int? _flashVerse;
  Timer? _wordTimer;

  VerseView get v => widget.view;
  List<ReaderItem> get _verses => v.para ?? [v.item];

  @override
  void initState() {
    super.initState();
    _register();
    _registerTourTargets();
    _flash.addStatusListener((st) {
      if (st == AnimationStatus.completed && mounted) setState(() => _flashVerse = null); // плашка мигания снимается
    });
    _maybeFlash();
  }

  @override
  void didUpdateWidget(_Block old) {
    super.didUpdateWidget(old);
    if (old.view.pane != v.pane || old.view.row != v.row) {
      _unregister(old.view.pane, old.view.row);
      _register();
    }
    _maybeFlash();
  }

  void _register() => (_handles[v.pane] ??= {})[v.row] = this;
  void _unregister(int pane, int row) {
    if (_handles[pane]?[row] == this) _handles[pane]!.remove(row);
  }

  @override
  void dispose() {
    _unregister(v.pane, v.row);
    _wordTimer?.cancel();
    _flash.dispose();
    super.dispose();
  }

  void _maybeFlash() {
    final m = v.mark;
    if (m == null || !m.flash || !v.settings.get<bool>('animations')) return;
    if (_flashed[v.pane] == m.stamp) return;
    if (DateTime.now().millisecondsSinceEpoch - m.stamp > kFlashMs) return;
    if (!_verses.any((it) => it.chapter == m.ref.chapter && it.verse == m.ref.verse)) return;
    _flashed[v.pane] = m.stamp;
    _flashVerse = m.ref.verse;
    _flash.forward(from: 0);
  }

  GlobalKey _key(int i) {
    while (_keys.length <= i) {
      _keys.add(GlobalKey());
    }
    return _keys[i];
  }

  // ---- геометрия (BlockHandle) ----
  RenderParagraph? _para(_Seg s) {
    final ro = s.key.currentContext?.findRenderObject();
    return ro is RenderParagraph && ro.hasSize ? ro : null;
  }

  double _segTop(_Seg s) {
    final block = _blockKey.currentContext?.findRenderObject();
    final ro = s.key.currentContext?.findRenderObject();
    if (block is! RenderBox || ro is! RenderBox) return 0;
    return ro.localToGlobal(Offset.zero, ancestor: block).dy;
  }

  (_Seg, _VR)? _find(int verse) {
    for (final s in _segs) {
      for (final r in s.vrs) {
        if (r.item.verse == verse) return (s, r);
      }
    }
    return null;
  }

  @override
  double? verseTop(int verse) {
    try {
      final f = _find(verse);
      final rp = f == null ? null : _para(f.$1);
      if (f == null || rp == null) return null;
      final boxes = rp.getBoxesForSelection(TextSelection(baseOffset: f.$2.start, extentOffset: f.$2.start + 1));
      return _segTop(f.$1) + (boxes.isEmpty ? 0 : boxes.first.top);
    } catch (_) {
      return null;
    }
  }

  @override
  double? verseBottom(int verse) {
    try {
      final f = _find(verse);
      final rp = f == null ? null : _para(f.$1);
      if (f == null || rp == null) return null;
      final boxes = rp.getBoxesForSelection(TextSelection(baseOffset: f.$2.end - 1, extentOffset: f.$2.end));
      return _segTop(f.$1) + (boxes.isEmpty ? rp.size.height : boxes.last.bottom);
    } catch (_) {
      return null;
    }
  }

  @override
  int? verseAtY(double y) {
    try {
      for (final s in _segs) {
        final rp = _para(s);
        if (rp == null) continue;
        final top = _segTop(s);
        if (y >= top + rp.size.height && s != _segs.last) continue;
        final pos = rp.getPositionForOffset(Offset(0, (y - top).clamp(0.0, rp.size.height))).offset;
        for (final r in s.vrs) {
          if (pos >= r.start && pos < r.end) return r.item.verse;
        }
        return s.vrs.last.item.verse;
      }
    } catch (_) {}
    return null;
  }

  // ---- рисование ----
  @override
  Widget build(BuildContext context) {
    ref.watch(decorVersionProvider);
    final verses = _verses;
    // Какие стихи блока выделены («0110»; пусто — ни одного): блок перестраивается только при смене своих стихов
    final selKey = ref.watch(selectionProvider.select((m) {
      final set = m[v.pane];
      if (set == null || set.isEmpty) return '';
      final k = [for (final it in verses) set.contains(VerseRef(v.book, it.chapter, it.verse)) ? '1' : '0'].join();
      return k.contains('1') ? k : '';
    }));
    final s = v.settings;
    final fs = s.d('fontSize');
    return ListenableBuilder(
      listenable: Listenable.merge([partSelection, activeWord, openComment]),
      builder: (context, _) {
        _segs = _assemble(context, selKey);
        // подстрочник с ивритом — слова справа налево
        _ilRtl = ModuleStore.instance.get(v.moduleId)?.features['interlinear'] == true &&
            !s.get<bool>('bookMode') &&
            s.get<bool>('ilOrig') && // без строки оригинала — слева направо: иначе русские слова читаются задом наперёд
            verses.any((it) => it.tokens.any((tk) => tk.orig != null && _hebrewRe.hasMatch(tk.orig!)));
        final cont = isContinuous(s);
        final children = <Widget>[];
        for (final seg in _segs) {
          children.addAll(seg.before);
          children.add(_segWidget(seg, cont, fs));
          children.addAll(seg.after);
        }
        final col = Column(key: _blockKey, crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: children);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: _tap,
          onLongPressStart: _longPress,
          child: cont ? Padding(padding: EdgeInsets.only(bottom: fs * 0.2), child: col) : col,
        );
      },
    );
  }

  static final _hebrewRe = RegExp(r'[\u0590-\u05FF]');
  bool _ilRtl = false;

  Widget _segWidget(_Seg seg, bool cont, double fs) {
    final s = v.settings;
    final pal = s.palette;
    final rtl = _ilRtl || Directionality.of(context) == TextDirection.rtl;
    final align = s.get<String>('textAlign') == 'justify' ? TextAlign.justify : (rtl ? TextAlign.start : textAlignOf(s));
    // иврит — своим шрифтом, как .text-col[dir="rtl"] { font-family: var(--font-hebrew) } в веб-версии
    final base = readerTextStyle(s).copyWith(color: pal.text, height: s.d('lineHeight'));
    final heb = rtl && isHebrewLang(ModuleStore.instance.get(v.moduleId)?.language);
    final style = heb ? base.copyWith(fontFamily: 'Noto Serif Hebrew', fontFamilyFallback: const ['Noto Serif'], fontVariations: null) : base;
    final hl = v.mark?.query != null;
    Widget paint(double hlOpacity) => Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _PlatePainter(seg.key, seg.plates, _flash, hlOpacity))));
    final text = Text.rich(key: seg.key, seg.span, textAlign: align, style: style, textDirection: _ilRtl ? TextDirection.rtl : null);
    final stack = hl
        ? TweenAnimationBuilder<double>(
            tween: Tween(end: v.mark!.fade ? 0.0 : 1.0),
            duration: s.get<bool>('animations') ? const Duration(milliseconds: 200) : Duration.zero,
            builder: (context, o, _) => Stack(fit: StackFit.passthrough, children: [paint(o), text]),
          )
        : Stack(fit: StackFit.passthrough, children: [paint(1), text]);
    if (cont) return stack;
    // Смена цвета фона плавная (пульс сердечка идёт ступеньками раз в 160 мс — между ними цвет перетекает)
    return TweenAnimationBuilder<Color?>(
      tween: ColorTween(end: seg.bg ?? pal.bg.withValues(alpha: 0)), // «нет фона» — прозрачный цвета страницы, чтобы затухание не темнело
      duration: s.get<bool>('animations') ? const Duration(milliseconds: 170) : Duration.zero,
      child: stack,
      builder: (context, bg, child) => Container(
        margin: EdgeInsets.only(bottom: fs * s.d('verseSpacing')),
        decoration: BoxDecoration(
          color: bg,
          border: seg.selected ? Border(left: BorderSide(color: pal.accent, width: 3)) : null,
          borderRadius: BorderRadius.circular(4),
        ),
        padding: seg.bg != null ? const EdgeInsets.symmetric(horizontal: 4) : EdgeInsets.zero,
        child: child,
      ),
    );
  }

  int _len(InlineSpan span) => span is TextSpan ? (span.text?.length ?? 0) + (span.children?.fold<int>(0, (a, c) => a + _len(c)) ?? 0) : 1;

  // Разбираем стихи блока на части, строим текст и подложки
  List<_Seg> _assemble(BuildContext context, String selKey) {
    final s = v.settings;
    final pal = s.palette;
    final fs = s.d('fontSize');
    final book = s.get<bool>('bookMode');
    final cont = isContinuous(s);
    final numbers = s.get<bool>('showVerseNumbers') && !book;
    final strongsOn = s.get<bool>('showStrongs') && !book;
    // подстрочник: каждое слово — столбик «перевод / оригинал / номер Стронга» (в режиме «как книга» — обычный текст)
    final interOn = !book && ModuleStore.instance.get(v.moduleId)?.features['interlinear'] == true;
    final verses = _verses;
    final ps = partSelection.value;
    final aw = activeWord.value;
    final mark = v.mark;
    final segs = <_Seg>[];
    _Seg? seg;
    var ch = <InlineSpan>[];
    var at = 0;
    void add(InlineSpan sp) {
      ch.add(sp);
      at += _len(sp);
    }

    void open() {
      seg = _Seg(_key(segs.length));
      segs.add(seg!);
      ch = [];
      at = 0;
      // «Как книга»: красная строка (text-indent 1,4 em)
      if (book && cont) add(WidgetSpan(child: SizedBox(width: fs * 1.4)));
    }

    // Неизменные в цикле значения — заранее, до цикла, без проверок «x != null && x.поле» внутри него: компилятор
    // Dart 3.13 (Flutter 3.47) выносит такое чтение поля из цикла раньше самой проверки (dart-lang/sdk#63413) —
    // в стеке остаётся мусор, и сборщик мусора падает (на iPhone с iOS 27 — вылет при запуске)
    final psPane = ps?.pane ?? -1;
    final psRef = ps?.ref;
    final psFrom = ps?.from;
    final psTo = ps?.to;
    final markQuery = mark?.query;
    final markCh = mark?.ref.chapter ?? -1;
    final markV = mark?.ref.verse ?? -1;
    final awPane = aw?.pane ?? -1;
    final awRef = aw?.ref;
    final awToken = aw?.token ?? -1;

    for (var k = 0; k < verses.length; k++) {
      final it = verses[k];
      final vref = VerseRef(v.book, it.chapter, it.verse);
      final decors = [for (final d in Hub.verseDecorators) d(context, ref, v.pane, v.moduleId, it, v.book)].whereType<VerseDecor>().toList();
      // перед стихом (введение к книге или главе) — отдельный блок: сплошной текст перед ним разрываем
      final above = decors.map((d) => d.above).whereType<Widget>().toList();
      if (above.isNotEmpty && _segHasVerses(seg)) {
        seg!.span = TextSpan(children: ch);
        seg = null;
      }
      if (seg == null) open();
      final cur = seg!;
      if (above.isNotEmpty) cur.before = [for (final w in above) Padding(padding: EdgeInsets.only(bottom: fs * s.d('verseSpacing')), child: w)];
      final partOn = psPane == v.pane && psRef == vref;
      final selected = (selKey.isNotEmpty && selKey[k] == '1') || partOn;
      final vr = _VR(it, at);
      cur.vrs.add(vr);
      if (!book) {
        for (final d in decors) {
          d.leading.forEach(add);
        }
      }
      vr.numberStart = at;
      if (numbers) {
        add(WidgetSpan(
          alignment: s.get<String>('verseNumPos') == 'inline' ? PlaceholderAlignment.middle : PlaceholderAlignment.top,
          child: Padding(
            // «По стихам»: у первой строки стиха — лёгкий отступ слева перед номером (как в веб-версии: .vnum)
            padding: EdgeInsets.only(left: cont ? 0 : fs * 0.4, right: fs * 0.2),
            child: Text('${it.verse}', style: TextStyle(fontSize: fs * s.d('verseNumSize'), color: pal.verseNum, height: 1)),
          ),
        ));
      }
      if (!book) {
        for (final d in decors) {
          d.afterNumber.forEach(add);
        }
      }
      vr.numberEnd = at;
      final tokens = it.tokens;
      final words = it.words;
      var wp = 0;
      for (var i = 0; i < tokens.length; i++) {
        final tk = tokens[i];
        final start = at;
        // слово с оригиналом без номера Стронга — Вульгата: тоже столбиком
        if (interOn && (tk.tagged || tk.orig != null)) {
          add(_interWord(tk, fs));
          // всё слово-столбик — один знак текста: нажатие и подсветка — по нему целиком
          while (wp < words.length && words[wp].token == i) {
            vr.words.add((start, at));
            vr.wordToken.add(i);
            wp++;
          }
          continue;
        }
        add(TextSpan(text: tk.text, style: tk.italic ? const TextStyle(fontStyle: FontStyle.italic) : null));
        while (wp < words.length && words[wp].token == i) {
          vr.words.add((start + words[wp].start, start + words[wp].end));
          vr.wordToken.add(i);
          wp++;
        }
        if (strongsOn && tk.tagged) {
          for (final n in tk.strongs) {
            final a = at;
            add(_strong(n, fs));
            vr.strongs.add((a, at, n));
          }
        }
      }
      final textEnd = at;
      if (!book) {
        for (final d in decors) {
          d.trailing.forEach(add);
        }
      }
      if (cont) add(const TextSpan(text: ' '));
      vr.end = at;

      // Подложки этого стиха
      // выделенный стих — 9 % акцента поверх страницы, как .verse.selected в веб-версии (не цвет линии: в «Контрасте» он тёмный)
      final bgColor = selected ? (cont ? mix(pal.accent, 0.16, pal.panel) : mix(pal.accent, 0.09, pal.bg)) : decors.map((d) => d.background).whereType<Color>().firstOrNull;
      if (cont) {
        if (bgColor != null) cur.plates.add(_Plate(vr.start, textEnd, bgColor, unify: true));
      } else {
        cur.bg = bgColor;
        cur.selected = selected;
      }
      (int, int)? range(int from, int to) {
        if (vr.words.isEmpty) return null;
        final a = from.clamp(0, vr.words.length - 1), z = to.clamp(0, vr.words.length - 1);
        return (vr.words[a < z ? a : z].$1, vr.words[a < z ? z : a].$2);
      }

      for (final d in decors) {
        for (final (a, b) in d.parts) {
          final r = range(a, b);
          if (r != null) cur.plates.add(_Plate(r.$1, r.$2, _love.withValues(alpha: 0.2), r: 6, inflate: 2, unify: true));
        }
      }
      final pf = partOn ? psFrom : null;
      final pt = partOn ? psTo : null;
      if (pf != null) {
        final r = range(pf, pt ?? pf);
        if (r != null) cur.plates.add(_Plate(r.$1, r.$2, pal.accent.withValues(alpha: 0.24), r: 6, inflate: 2, unify: true));
      }
      if (markQuery != null && markCh == it.chapter && markV == it.verse) {
        for (final wi in highlightWords(it, markQuery)) {
          if (wi < vr.words.length) cur.plates.add(_Plate(vr.words[wi].$1, vr.words[wi].$2, pal.hl, kind: 2));
        }
      }
      if (awPane == v.pane && awRef == vref && awToken >= 0 && awToken < vr.words.length) {
        final w = vr.words[awToken];
        cur.plates.add(_Plate(w.$1, w.$2, pal.accent.withValues(alpha: 0.26), inflate: 2));
      }
      if (_flashVerse == it.verse && _flash.isAnimating) {
        cur.plates.add(_Plate(vr.start, textEnd, pal.hl, inflate: 4, unify: true, kind: 1));
      }

      // Под стихом: выбор части стиха (PartInline) вместо строки действий выделения
      final below = partOn ? <Widget>[_PartInline(pane: v.pane, ps: ps!, item: it, book: v.book)] : decors.map((d) => d.below).whereType<Widget>().toList();
      if (below.isNotEmpty) {
        cur.after = [
          for (final w in below) Padding(padding: EdgeInsets.only(bottom: partOn ? 0 : fs * s.d('verseSpacing')), child: w),
        ];
        if (cont) {
          cur.span = TextSpan(children: ch);
          seg = null;
        }
      }
      if (!cont) cur.span = TextSpan(children: ch);
    }
    if (seg != null && cont) seg!.span = TextSpan(children: ch);
    return segs;
  }

  // Слово подстрочника (.iw в веб-версии): сверху перевод слова, под ним слово оригинала (иврит — справа налево),
  // ниже — номер Стронга без буквы и нулей. «·» — слово оригинала без перевода (обычно артикль): сверху пусто
  InlineSpan _interWord(Token tk, double fs) {
    final s = v.settings;
    final pal = s.palette;
    final base = readerTextStyle(s).copyWith(color: pal.text, height: 1.25);
    final heb = tk.orig != null && RegExp(r'[\u0590-\u05FF]').hasMatch(tk.orig!);
    final num = tk.strongs.isNotEmpty ? tk.strongs.first.replaceFirst(RegExp(r'^[HG]0*'), '') : '';
    // только латинский оригинал (Вульгата): греческое слово без номера (у Винокурова такие есть) — обычная колонка
    final origFirst = tk.strongs.isEmpty && tk.orig != null && !RegExp(r'[\u0370-\u03FF\u1F00-\u1FFF]').hasMatch(tk.orig!);
    return WidgetSpan(
      alignment: PlaceholderAlignment.baseline,
      baseline: TextBaseline.alphabetic,
      child: Padding(
        padding: EdgeInsets.only(right: fs * 0.12, bottom: fs * 0.25),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          // Вульгата (оригинал без номера Стронга): сверху латинское слово крупно, под ним русское значение
          if (origFirst && s.get<bool>('ilOrig') != false) Text(tk.orig!, style: TextStyle(fontSize: fs, height: 1.25, color: pal.text, fontFamily: 'serif')),
          // строки слова скрываются переключателями на панели подстрочника (ilGloss, ilOrig, ilStrong)
          if (s.get<bool>('ilGloss') != false)
            Text(tk.text == '·' ? ' ' : tk.text,
                textDirection: heb ? TextDirection.ltr : null,
                style: origFirst
                    ? base.copyWith(fontSize: fs * 0.78, height: 1.2, color: mix(pal.text, 0.75, pal.bg), fontStyle: tk.italic ? FontStyle.italic : null)
                    : base.copyWith(fontSize: fs, fontStyle: tk.italic ? FontStyle.italic : null)),
          if (!origFirst && tk.orig != null && s.get<bool>('ilOrig') != false)
            Text(
              tk.orig!,
              textDirection: heb ? TextDirection.rtl : TextDirection.ltr,
              style: TextStyle(fontSize: fs * 0.78, height: 1.2, color: mix(pal.text, 0.75, pal.bg), fontFamily: heb ? 'Noto Serif Hebrew' : null),
            ),
          // у Вульгаты номера нет — третьей строки тоже нет
          if (tk.orig != null && tk.strongs.isNotEmpty && s.get<bool>('ilStrong') != false) Text(num, style: TextStyle(fontSize: fs * 0.5, height: 1.2, color: strongColor(s))),
        ]),
      ),
    );
  }

  // Номера Стронга: размер, цвет и положение (над строкой / в строке / под строкой) — по настройкам
  InlineSpan _strong(String nums, double fs) {
    final s = v.settings;
    final style = TextStyle(fontSize: fs * s.d('strongSize'), color: strongColor(s), height: 1);
    final pos = s.get<String>('strongPos');
    if (pos == 'inline') return TextSpan(text: ' $nums', style: style);
    return WidgetSpan(
      alignment: pos == 'sub' ? PlaceholderAlignment.bottom : PlaceholderAlignment.top,
      child: Padding(padding: EdgeInsets.only(left: fs * 0.12), child: Text(nums, style: style)),
    );
  }

  // ---- нажатия ----
  void _longPress(LongPressStartDetails d) {
    final vr = _hit(d.globalPosition)?.$3;
    if (vr == null) return;
    HapticFeedback.selectionClick();
    activeWord.value = null;
    ref.read(selectionProvider.notifier).toggle(v.pane, vr.ref(v.book));
  }

  // Абзац и стих под пальцем: (часть, её текст, стих, место в тексте, точка в координатах текста)
  (_Seg, RenderParagraph, _VR, int, Offset)? _hit(Offset global) {
    _Seg? best;
    RenderParagraph? bestRp;
    var bestD = double.infinity;
    for (final s in _segs) {
      final rp = _para(s);
      if (rp == null) continue;
      final local = rp.globalToLocal(global);
      final dy = local.dy < 0 ? -local.dy : (local.dy > rp.size.height ? local.dy - rp.size.height : 0.0);
      if (dy < bestD) {
        bestD = dy;
        best = s;
        bestRp = rp;
      }
    }
    if (best == null || bestRp == null || best.vrs.isEmpty) return null;
    final local = bestRp.globalToLocal(global);
    final pos = bestRp.getPositionForOffset(local).offset;
    var vr = best.vrs.last;
    for (final r in best.vrs) {
      if (pos >= r.start && pos < r.end) {
        vr = r;
        break;
      }
    }
    return (best, bestRp, vr, pos, local);
  }

  bool _on(RenderParagraph rp, int a, int b, Offset local, double slack) {
    if (b <= a) return false;
    for (final box in rp.getBoxesForSelection(TextSelection(baseOffset: a, extentOffset: b))) {
      if (box.toRect().inflate(slack).contains(local)) return true;
    }
    return false;
  }

  void _tap(TapUpDetails d) {
    final h = _hit(d.globalPosition);
    if (h == null) return;
    final (_, rp, vr, pos, local) = h;
    final s = v.settings;
    final vref = vr.ref(v.book);
    final sel = ref.read(selectionProvider.notifier);
    // Номер стиха — выделить стих
    if (s.get<bool>('showVerseNumbers') && !s.get<bool>('bookMode') && _on(rp, vr.numberStart, vr.numberEnd, local, 8)) {
      activeWord.value = null;
      sel.toggle(v.pane, vref);
      return;
    }
    // Слово под пальцем
    int? wi;
    for (var i = 0; i < vr.words.length; i++) {
      final (a, b) = vr.words[i];
      if (pos >= a - 1 && pos <= b + 1 && _on(rp, a, b, local, 2)) {
        wi = i;
        break;
      }
    }
    // Выбор части стиха: нажатия по словам этого стиха задают начало и конец
    final ps = partSelection.value;
    if (ps != null && ps.pane == v.pane && ps.ref == vref) {
      if (wi != null) {
        partSelection.value = ps.from == null || ps.to != null ? PartSelection(ps.pane, ps.ref, ps.moduleId, from: wi) : PartSelection(ps.pane, ps.ref, ps.moduleId, from: ps.from, to: wi);
      }
      return;
    }
    // Уже есть выделение — нажатие на стих добавляет или снимает его
    if (ref.read(selectionProvider)[v.pane]?.isNotEmpty ?? false) {
      activeWord.value = null;
      sel.toggle(v.pane, vref);
      return;
    }
    // Двойное касание стиха — в любимые (одиночное нажатие на слово ждёт эту паузу)
    if (Hub.onVerseDoubleTap != null && _isDoubleTap('${v.pane}|${vref.book}.${vref.chapter}.${vref.verse}')) {
      _wordTimer?.cancel();
      activeWord.value = null;
      Hub.onVerseDoubleTap!(context, ref, v.pane, vref, v.moduleId);
      return;
    }
    // Номер Стронга
    for (final (a, b, n) in vr.strongs) {
      if (_on(rp, a, b, local, 6)) {
        _wordTimer?.cancel();
        activeWord.value = null;
        Hub.openStrong?.call(context, ref, v.pane, vref, n);
        return;
      }
    }
    if (wi == null) {
      activeWord.value = null;
      return;
    }
    final word = wi;
    activeWord.value = (pane: v.pane, ref: vref, token: word);
    _wordTimer?.cancel();
    if (Hub.onVerseDoubleTap == null) {
      _fireWord(vr, word);
    } else {
      _wordTimer = Timer(const Duration(milliseconds: kDoubleTapMs), () => _fireWord(vr, word));
    }
  }

  void _fireWord(_VR first, int wi) {
    var vr = first;
    if (!mounted) return;
    final a = activeWord.value;
    if (a == null || a.pane != v.pane || a.token != wi || a.ref != vr.ref(v.book)) return;
    // Блок мог перестроиться (подсветка слова) — берём стих из актуальной раскладки
    _Seg? seg;
    for (final s in _segs) {
      for (final r in s.vrs) {
        if (r.item == vr.item) {
          seg = s;
          vr = r;
        }
      }
    }
    final rp = seg == null ? null : _para(seg);
    if (rp == null || wi >= vr.words.length) return;
    final tk = vr.item.tokens[vr.wordToken[wi]];
    final (from, to) = vr.words[wi];
    final w = vr.item.words[wi];
    final token = tk.tagged ? tk : Token(tk.text.substring(w.start, w.end), italic: tk.italic);
    final boxes = rp.getBoxesForSelection(TextSelection(baseOffset: from, extentOffset: to));
    final box = boxes.isNotEmpty ? boxes.first.toRect() : const Rect.fromLTWH(0, 0, 1, 1);
    final topLeft = rp.localToGlobal(box.topLeft);
    Hub.onWordTap?.call(context, ref, WordTap(pane: v.pane, moduleId: v.moduleId, ref: vr.ref(v.book), token: token, tokenIndex: vr.wordToken[wi], rect: topLeft & box.size, verseText: vr.item.text));
  }
}

// ---- подложки под текстом ----

class _Plate {
  const _Plate(this.a, this.b, this.color, {this.r = 3, this.inflate = 0, this.unify = false, this.kind = 0});
  final int a, b;
  final Color color;
  final double r;
  final double inflate;
  final bool unify; // одна цельная плашка по строкам (иначе — по куску на слово)
  final int kind; // 0 обычная, 1 мигание стиха, 2 найденное слово (гаснет)
}

// Подсветка: первые две секунды — полный цвет, последние 0,2 с — плавно гаснет
double _flashAlpha(double t) {
  const hold = 2000 / kFlashMs;
  if (t <= hold) return 1;
  final k = (t - hold) / (1 - hold);
  return 1 - Curves.easeOut.transform(k.clamp(0.0, 1.0));
}

class _PlatePainter extends CustomPainter {
  _PlatePainter(this.key, this.plates, this.flash, this.hl) : super(repaint: flash);
  final GlobalKey key;
  final List<_Plate> plates;
  final Animation<double> flash;
  final double hl;

  @override
  void paint(Canvas canvas, Size size) {
    if (plates.isEmpty) return;
    final rp = key.currentContext?.findRenderObject();
    if (rp is! RenderParagraph || !rp.hasSize) return;
    for (final p in plates) {
      var color = p.color;
      if (p.kind == 1) {
        if (!flash.isAnimating) continue;
        color = color.withValues(alpha: color.a * _flashAlpha(flash.value));
      } else if (p.kind == 2) {
        color = color.withValues(alpha: color.a * hl);
      }
      if (color.a <= 0) continue;
      List<TextBox> boxes;
      try {
        boxes = rp.getBoxesForSelection(TextSelection(baseOffset: p.a, extentOffset: p.b));
      } catch (_) {
        continue;
      }
      final paint = Paint()..color = color;
      if (!p.unify) {
        for (final b in boxes) {
          canvas.drawRRect(RRect.fromRectAndRadius(b.toRect().inflate(p.inflate), Radius.circular(p.r)), paint);
        }
        continue;
      }
      final lines = lineRects(boxes);
      if (lines.isEmpty) continue;
      lines.sort((x, y) => x.top.compareTo(y.top));
      canvas.drawPath(partPlatePath(lines, p.r, p.inflate), paint);
    }
  }

  @override
  bool shouldRepaint(_PlatePainter old) => true;
}

// ---- «Часть стиха»: строка под стихом (PartInline в BibleReader.jsx) ----

class _PartInline extends ConsumerWidget {
  const _PartInline({required this.pane, required this.ps, required this.item, required this.book});
  final int pane;
  final PartSelection ps;
  final ReaderItem item;
  final String book;

  void _done(WidgetRef ref) {
    partSelection.value = null;
    ref.read(selectionProvider.notifier).clear(pane);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = ref.watch(settingsProvider.select((s) => s.palette));
    final from = ps.from;
    final lo = from == null ? 0 : (ps.to == null ? from : (from < ps.to! ? from : ps.to!));
    final hi = from == null ? 0 : (ps.to == null ? from : (from < ps.to! ? ps.to! : from));
    final text = from == null ? '' : partText(item.tokens, item.words, lo, hi);
    final ready = from != null && text.isNotEmpty;
    final at = VerseRef(book, item.chapter, item.verse);
    final label = '${Books.instance.meta(book).short} ${item.chapter}:${item.verse}';
    const h = 44.0; // все кнопки строки — одной высоты
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius * 0.75), side: BorderSide(color: pal.line));
    // часть общей кнопки «♥ | копировать | ×»: значок 44×44, выключенный — бледнее
    Widget seg(IconData icon, String tip, VoidCallback? onTap) => Tooltip(
          message: tip,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(width: h, height: h, child: AIcon(ico(icon), size: 18, color: onTap == null ? pal.text.withValues(alpha: 0.4) : pal.text)),
          ),
        );
    Widget divider() => Container(width: 1, height: h - 16, color: pal.line);

    return Padding(
      padding: const EdgeInsets.only(top: 3.2, bottom: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text(ready ? '«$text»' : t('Нажмите на первое и последнее слово.'), style: TextStyle(fontSize: 14.4, height: 1.4, fontStyle: FontStyle.italic, color: pal.muted)),
        const SizedBox(height: 8),
        // «В проповедь» — цельная кнопка; «♥ | копировать | ×» — одна кнопка, разделённая вертикальными линиями
        Row(children: [
          Expanded(
            child: Opacity(
              opacity: ready ? 1 : 0.5,
              child: Material(
                color: pal.accent,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(kRadius * 0.75)),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: ready
                      ? () {
                          Hub.addFragmentToSermon?.call(context, ref, at, ps.moduleId, text);
                          _done(ref);
                        }
                      : null,
                  child: SizedBox(
                    height: h,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          AIcon(ico(LucideIcons.scrollText), size: 17, color: pal.onAccent),
                          const SizedBox(width: 6),
                          Text(t('В проповедь'), maxLines: 1, style: TextStyle(fontSize: 15.7, fontWeight: FontWeight.w500, color: pal.onAccent)),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Material(
            color: pal.panel,
            shape: shape,
            clipBehavior: Clip.antiAlias,
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              seg(
                LucideIcons.heart,
                t('В любимые'),
                ready
                    ? () {
                        Hub.addFavoritePart?.call(context, ref, at, ps.moduleId, lo, hi, text);
                        _done(ref);
                      }
                    : null,
              ),
              divider(),
              seg(
                LucideIcons.copy,
                t('Копировать'),
                ready
                    ? () async {
                        final q = '"${text.replaceAll(RegExp(r'\s+'), ' ').trim()}" - $label';
                        await Clipboard.setData(ClipboardData(text: q));
                        Hub.toast(t('Часть стиха скопирована'));
                        _done(ref);
                      }
                    : null,
              ),
              divider(),
              seg(LucideIcons.x, t('Отмена'), () => partSelection.value = null),
            ]),
          ),
        ]),
      ]),
    );
  }
}

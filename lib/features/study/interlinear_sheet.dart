// Подстрочник стиха (InterlinearSheet.jsx): вкладки Синодальный / Винокуров / Вульгата (Новый Завет) и
// Еврейский / Септуагинта / Вульгата (Ветхий Завет). Слово оригинала, под ним — чтение, перевод и номер Стронга.
// Иврит — справа налево. Нажатие на слово открывает статью словаря с точной формой слова. Стрелки — соседние стихи.
// Озвучка слов (ORIG_AUDIO) выключена, как в веб-версии.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/books.dart';
import '../../core/i18n.dart';
import '../../core/modules.dart';
import '../../core/panes.dart';
import '../../core/settings.dart';
import '../../ui/kit.dart';
import '../bookmarks/marks.dart';
import '../bookmarks/sheets.dart' show showCollectSheet, showNoteSheet;
import '../bookmarks/ui.dart' show toast;
import '../hub.dart';
import '../shell/fonts.dart' show readerTextStyle;
import 'dictionary_sheet.dart';
import 'interlinear.dart';
import 'sheet.dart';
import 'study_data.dart';
import 'translit.dart';

/// Hub.openInterlinear
Future<void> openInterlinearSheet(BuildContext context, WidgetRef ref, VerseRef at, String moduleId) =>
    showSheet(context, InterlinearSheet(at: at, moduleId: moduleId), size: SheetSize.full);

class InterlinearSheet extends ConsumerStatefulWidget {
  const InterlinearSheet({super.key, required this.at, required this.moduleId});
  final VerseRef at;
  final String moduleId;
  @override
  ConsumerState<InterlinearSheet> createState() => _InterlinearSheetState();
}

enum _Status { loading, install, none, error, ok }

class _InterlinearSheetState extends ConsumerState<InterlinearSheet> with SingleTickerProviderStateMixin {
  /// На сколько сдвинуты слова, пока перевод тянут пальцем (в пикселях)
  late final AnimationController _drag = AnimationController.unbounded(vsync: this, value: 0);
  /// Показанный сейчас стих; пока грузится соседний, на экране остаётся прежний
  late VerseRef _ref = widget.at;
  /// Стих, который загружается (быстрые нажатия стрелок идут от него)
  late VerseRef _target = widget.at;
  _Status _status = _Status.loading;
  String _label = '';
  String _error = '';
  List<IlWord> _words = const [];
  String _ru = '';
  int _gen = 0;
  // Откуда въезжает следующий вид: 1 — справа (вперёд), -1 — слева
  int _dir = 1;
  // Новый Завет: vin | syn | vulg (всегда открывается на Винокурове); Ветхий Завет: lxx | heb (синодальный под еврейскими
  // словами) | vulg — выбор запоминается; из еврейского текста — синодальный
  String _source = 'vin';
  String _otSource = 'lxx';
  // Как оформлены показанные слова (меняются вместе со словами, а не раньше)
  bool _shownHebrew = false;
  bool _shownLatin = false;
  String _shownCur = '';

  bool get _ot => !isNt(_target.book);
  bool get _vin => !_ot && _source == 'vin';
  bool get _lxx => _ot && _otSource == 'lxx';
  bool get _vulg => (_ot ? _otSource : _source) == 'vulg';
  bool get _hebrew => _ot && !_lxx && !_vulg;
  String get _cur => _vulg ? 'vulg' : (_ot ? (_lxx ? 'lxx' : 'heb') : (_vin ? 'vin' : 'syn'));

  @override
  void dispose() {
    _drag.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (!isNt(widget.at.book)) {
      _otSource = _fromHebrew ? 'heb' : prefs.getString('ilSourceOT') ?? 'lxx';
      if (_dc && _otSource == 'heb') _otSource = 'lxx';
    }
    _load();
  }

  Future<void> _load() async {
    final gen = ++_gen;
    final target = _target;
    final cur = _cur, hebrew = _hebrew, latin = _vulg;
    // первая загрузка — показываем «Загрузка…»; потом старое остаётся на экране, пока готовится новое
    if (_shownCur.isEmpty && _status != _Status.loading) setState(() => _status = _Status.loading);
    try {
      if (originalFor(target.book) == null) return setState(() => _status = _Status.none);
      void progress(double p, String label) {
        if (gen == _gen && mounted) {
          setState(() {
            _status = _Status.install;
            _label = label;
          });
        }
      }

      if (!_lxx && !_vulg) await ensureOriginal(target.book, progress);
      final words = _lxx
          ? await lxxInterlinear(target, progress)
          : _vulg
              ? await vulgInterlinear(target, progress)
              : _vin
                  ? await vinInterlinear(target, progress)
                  : origInterlinear(target);
      final ru = StudyData.verse(widget.moduleId, target);
      if (gen != _gen || !mounted) return;
      setState(() {
        _ref = target;
        _words = words ?? const [];
        _ru = ru == null ? '' : plainOf(ru);
        _shownCur = cur;
        _shownHebrew = hebrew;
        _shownLatin = latin;
        _status = _Status.ok;
      });
    } catch (e) {
      if (gen == _gen && mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _status = _Status.error;
        });
      }
    }
  }

  void _pick(String v) {
    final order = _order;
    _dir = order.indexOf(v) >= order.indexOf(_cur) ? 1 : -1;
    setState(() {
      if (_ot) {
        _otSource = v;
        prefs.setString('ilSourceOT', v);
      } else {
        _source = v;
      }
    });
    _load();
  }

  /// Окно открыли из еврейского текста
  bool get _fromHebrew => widget.moduleId == 'oshb' || ModuleStore.instance.get(widget.moduleId)?.language == 'he';

  /// Неканоническая книга: еврейского оригинала нет
  bool get _dc => Books.instance.meta(widget.at.book).dc;

  List<String> get _order => !_ot
      ? const ['vin', 'syn', 'vulg']
      : _dc
          ? const ['lxx', 'vulg']
          : _fromHebrew
              ? const ['heb', 'lxx', 'vulg']
              : const ['lxx', 'heb', 'vulg'];

  String _sourceName(String v) => switch (v) {
        'syn' || 'heb' => t('Синодальный'),
        'vulg' => t('Вульгата'),
        // Ветхий Завет: под словами Септуагинты — тот же Винокуров, что и в Новом
        'lxx' => vinOtBooks.contains(_target.book) ? t('Винокуров') : t('Септуагинта'),
        _ => t('Винокуров'),
      };

  /// Соседний стих по оригинальному тексту (с переходом через главу); на краю книги — нет
  VerseRef? _verseAt(int d) {
    final id = _lxx ? lxxModule : _vulg ? vulgModule : originalFor(_target.book);
    if (id == null || !StudyData.isInstalled(id)) return null;
    var chapter = _target.chapter, verse = _target.verse + d;
    if (verse < 1) {
      if (chapter == 1) return null;
      chapter -= 1;
      final n = StudyData.verseCount(id, _target.book, chapter);
      verse = n == 0 ? 1 : n;
    } else if (verse > StudyData.verseCount(id, _target.book, chapter)) {
      if (chapter >= StudyData.chapterCount(id, _target.book)) return null;
      chapter += 1;
      verse = 1;
    }
    return VerseRef(_target.book, chapter, verse);
  }

  /// Стих листается пальцем: страница (стих вместе со словами) идёт за пальцем; увели дальше пятой части ширины или
  /// легонько смахнули — стих сменится с той же анимацией, что и по стрелкам, иначе всё вернётся на место. Смахнули
  /// обратно — остаёмся. У начала и конца книги — упругий предел. Пока палец ведёт вбок, прокрутка вверх и вниз стоит:
  /// горизонтальное движение забирает этот распознаватель целиком
  void _dragUpdate(DragUpdateDetails d) {
    final dx = d.delta.dx;
    final towards = _drag.value + dx;
    final has = _verseAt(towards < 0 ? 1 : -1) != null;
    _drag.value += has ? dx : dx * 0.3;
  }

  void _dragEnd(DragEndDetails d, double width) {
    final v = d.primaryVelocity ?? 0;
    final x = _drag.value;
    final quick = v.abs() > 250;
    final go = quick ? (v < 0) == (x < 0) : x.abs() > width * 0.2;
    if (go && x.abs() > 12) _step(x < 0 ? 1 : -1);
    _drag.animateTo(0, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic);
  }

  void _step(int d) {
    final next = _verseAt(d);
    if (next == null) return;
    _dir = d > 0 ? 1 : -1;
    _target = next;
    _load();
  }

  void _open(IlWord w) {
    if (w.strongs == null) return;
    final pane = paneOf(ref.read(panesProvider), widget.moduleId);
    openDictionary(
      context,
      DictRequest(
        text: w.gloss.isNotEmpty ? w.gloss : w.text,
        strongs: w.strongs!,
        morph: w.morph != null ? [w.morph!] : const [],
        ref: _ref,
        pane: pane,
        origWord: OrigInfo(orig: w.text, morph: w.morph, num: w.num),
        autoOpen: true,
        fromInterlinear: true,
      ),
      full: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final pal = ref.watch(settingsProvider.select((s) => s.palette));
    final subtitle = _vulg
        ? t('Вульгата (Климентина) · значения по словарю')
        : _lxx
            ? (_words.any((w) => !w.guess) ? t('Септуагинта (Ральфс) · А. Винокуров') : t('Септуагинта (Свит) · значения по словарю'))
            : _hebrew
                ? t('Еврейский текст (OSHB) · синодальный')
                : _vin
                    ? t('Греческий текст (UBS3) · А. Винокуров')
                    : t('Греческий текст (Робинсон — Пирпонт) · синодальный');
    Widget body;
    switch (_status) {
      case _Status.loading:
      case _Status.install:
        body = SheetList(children: [Loading(_status == _Status.install ? '${t('Загружаю оригинал…')} $_label' : t('Загрузка…'))]);
      case _Status.none:
        body = SheetList(children: [Text(t('Для этой книги нет оригинала.'), style: TextStyle(color: pal.muted))]);
      case _Status.error:
        body = SheetList(children: [WarnBox(child: Text(_error))]);
      case _Status.ok:
        body = _okBody(pal);
    }
    return SheetScaffold(
      title: t('Подстрочник · {ref}', {'ref': fmtRef(_ref)}),
      subtitle: subtitle,
      headerExtra: [
        IconBtn(icon: LucideIcons.chevronLeft, tooltip: t('Предыдущий стих'), onTap: () => _step(-1)),
        IconBtn(icon: LucideIcons.chevronRight, tooltip: t('Следующий стих'), onTap: () => _step(1)),
      ],
      body: body,
    );
  }

  /// Любимые, закладка, заметка, в проповедь, копировать, поделиться и меню «⋯» (подборка, картинка со стихом) над стихом
  Widget _actions(Palette pal) {
    final marks = ref.watch(marksProvider);
    final at = _ref;
    final mod = widget.moduleId;
    final fav = marks.isFavorite(at);
    final bm = marks.isBookmarked(at);
    final hasNote = marks.noteOf(at) != null;
    String cut(String x) => x.length <= 160 ? x : x.substring(0, 160);

    Widget btn(IconData icon, String tip, VoidCallback f, {bool on = false}) => Tooltip(
          message: tip,
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: f,
            child: SizedBox(width: 46, height: 44, child: Center(child: Icon(icon, size: 22, color: on ? pal.accent : pal.text))),
          ),
        );

    Future<void> share() async {
      final text = quoteText(mod, [at]);
      try {
        await SharePlus.instance.share(ShareParams(text: text));
      } catch (_) {
        Clipboard.setData(ClipboardData(text: text));
        if (mounted) toast(context, t('Поделиться нельзя — текст скопирован'));
      }
    }

    // компактная панель по центру: только значки
    return Center(child: Container(
      height: 44,
      padding: const EdgeInsets.symmetric(horizontal: 6),
      // плавает над словами: непрозрачная плашка с тенью
      decoration: BoxDecoration(
        color: pal.panel,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: mix(pal.text, 0.09, pal.panel)),
        boxShadow: const [BoxShadow(color: Color(0x26000000), blurRadius: 14, offset: Offset(0, 4))],
      ),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        btn(LucideIcons.heart, fav ? t('Убрать из любимых') : t('В любимые'), () => ref.read(marksProvider.notifier).setFavorites([(at, selectionText(mod, [at]))], !fav), on: fav),
        btn(bm ? LucideIcons.bookmarkCheck : LucideIcons.bookmark, bm ? t('Убрать закладку') : t('Закладка: продолжить отсюда'),
            () => ref.read(marksProvider.notifier).toggleBookmark(at, bm ? '' : cut(selectionText(mod, [at]))), on: bm),
        btn(LucideIcons.notebookPen, hasNote ? t('Открыть заметку') : t('Добавить заметку'), () => showNoteSheet(context, [at], mod), on: hasNote),
        if (Hub.addToSermon != null) btn(LucideIcons.scrollText, t('В проповедь'), () => Hub.addToSermon!(context, ref, [at], mod)),
        btn(LucideIcons.copy, t('Копировать'), () {
          Clipboard.setData(ClipboardData(text: quoteText(mod, [at])));
          toast(context, t('Стих скопирован'));
        }),
        PopupMenuButton<int>(
            tooltip: t('Ещё действия'),
            color: pal.panel,
            padding: EdgeInsets.zero,
            position: PopupMenuPosition.under,
            onSelected: (i) {
              if (i == 2) share();
              if (i == 0) showCollectSheet(context, [at], mod);
              if (i == 1 && Hub.openVerseImage != null) Hub.openVerseImage!(context, ref, [at], mod);
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 2, child: Text(t('Поделиться'))),
              PopupMenuItem(value: 0, child: Text(t('В подборку…'))),
              if (Hub.openVerseImage != null) PopupMenuItem(value: 1, child: Text(t('Картинка со стихом'))),
            ],
            child: SizedBox(width: 46, height: 44, child: Center(child: Icon(LucideIcons.ellipsis, size: 22, color: pal.text))),
          ),
      ]),
    ));
  }

  /// Подсказка под словами: коротко, что это за перевод
  String get _hint => _shownCur == 'vin'
      ? t('Подстрочный перевод Нового Завета А. Винокурова.')
      : _shownCur == 'lxx'
          ? (_words.any((w) => !w.guess)
              ? t('Септуагинта (изд. А. Ральфса) и подстрочный перевод А. Винокурова. Под словом: чтение, перевод и номер Стронга. Нажмите на слово — откроется словарь.')
              : t('Септуагинта — греческий Ветхий Завет (изд. Г. Б. Свита). Под словом: чтение, значение и номер Стронга. Нажмите на слово — откроется словарь.'))
          : _shownCur == 'vulg'
              ? t('Латинская Вульгата; под словами — значение и начальная форма.')
              : _shownCur == 'heb'
                  ? t('Под словом: чтение, перевод и номер Стронга; бледным — обычное значение. Нажмите на слово — откроется словарь.')
                  : t('Синодальный перевод; под словами — оригинал, чтение и номер Стронга.');

  Widget _okBody(Palette pal) {
    final rtl = _shownHebrew;
    final key = ValueKey('${_ref.chapter}:${_ref.verse}:$_shownCur');
    // отступ снизу — из тела окна (там к нему прибавлены вкладки, лежащие поверх окна): иначе последние слова
    // уходили под нижнее меню и были видны, только пока тянешь
    final content = Builder(
      key: key,
      builder: (inner) => SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(16, 6, 16, 24 + MediaQuery.paddingOf(inner).bottom + 44 + 16 + 8), // 44 — панель действий, 16 — её отступ от края
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (_words.isEmpty) Text(t('В оригинале этого стиха нет.'), style: TextStyle(color: pal.muted)),
        if ((_shownCur == 'lxx' || _shownCur == 'vulg') && _words.isNotEmpty)
          Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(t('Под словами — значения по словарю, а не перевод.'), style: TextStyle(color: pal.muted, fontSize: 12.9))), // .muted.small
        Directionality(
          textDirection: rtl ? TextDirection.rtl : TextDirection.ltr,
          child: Wrap(spacing: 6, runSpacing: 10, children: [for (final w in _words) _Cell(word: w, hebrew: rtl, latin: _shownLatin, lxx: _shownCur == 'lxx', onTap: () => _open(w))]),
        ),
        const SizedBox(height: 12),
        Text(_hint, style: TextStyle(color: pal.muted, fontSize: 13.6)), // .sheet-hint
      ]),
    ),
    );
    // функции над стихом — плавающей панелью внизу окна, отступ от края 16, как по бокам; выше вкладок (они лежат поверх окна)
    return Builder(builder: (ctx) {
      final inset = MediaQuery.paddingOf(ctx).bottom;
      return Stack(children: [
        Positioned.fill(child: _wordsView(pal, content, key)),
        if (_ru.isNotEmpty) Positioned(left: 16, right: 16, bottom: inset + 16, child: _actions(pal)),
      ]);
    });
  }

  Widget _wordsView(Palette pal, Widget content, Key key) {
    final verseKey = ValueKey('${_ref.chapter}:${_ref.verse}');
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      // слова идут за пальцем: влево — следующий стих, вправо — предыдущий (перевод выбирают в меню сверху)
      onHorizontalDragUpdate: _dragUpdate,
      onHorizontalDragEnd: (d) => _dragEnd(d, MediaQuery.sizeOf(context).width),
      onHorizontalDragCancel: () => _drag.animateTo(0, duration: const Duration(milliseconds: 280), curve: Curves.easeOutCubic),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        // закреплён только переключатель переводов; стих и слова под ним — одна страница, листается целиком
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
          child: _SourcePicker(
            value: _cur,
            onChanged: _pick,
            options: [for (final v in _order) (v, _sourceName(v))],
          ),
        ),
        Expanded(
          // страница уезжает целиком, на её место въезжает другая — в сторону смахивания
          child: ClipRect(
            child: AnimatedBuilder(
              animation: _drag,
              builder: (_, child) => Transform.translate(offset: Offset(_drag.value, 0), child: child),
              child: _slide(
                verseKey,
                Column(key: verseKey, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  if (_ru.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 6), child: _QuoteCard(verse: _ref.verse, text: _ru)),
                  // другой перевод: стих стоит на месте, въезжают только слова
                  Expanded(child: ClipRect(child: _slide(key, content))),
                ]),
              ),
            ),
          ),
        ),
      ]),
    );
  }

  /// Смена показанного: новое въезжает с той стороны, куда листают, прежнее уезжает
  Widget _slide(Key key, Widget child) => AnimatedSwitcher(
        duration: const Duration(milliseconds: 280),
        switchInCurve: Curves.easeOutCubic,
        switchOutCurve: Curves.easeOutCubic,
        layoutBuilder: (cur, prev) => Stack(fit: StackFit.expand, children: [...prev, ?cur]),
        transitionBuilder: (child, anim) {
          final incoming = child.key == key;
          final from = Offset(incoming ? _dir.toDouble() : -_dir.toDouble(), 0);
          return SlideTransition(position: Tween(begin: from, end: Offset.zero).animate(anim), child: child);
        },
        child: child,
      );
}

/// Стих с номером на карточке: компактная, длинный стих прокручивается внутри (не отнимает место у слов)
class _QuoteCard extends ConsumerWidget {
  const _QuoteCard({required this.verse, required this.text});
  final int verse;
  final String text;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = ref.watch(settingsProvider.select((s) => s.palette));
    final settings = ref.watch(settingsProvider);
    return Container(
      width: double.infinity,
      constraints: const BoxConstraints(maxHeight: 132),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: mix(pal.text, 0.055, pal.panel), borderRadius: BorderRadius.circular(18)),
      child: SingleChildScrollView(
        child: Text.rich(
          TextSpan(children: [
            TextSpan(text: '$verse ', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: pal.accent, fontFeatures: const [FontFeature.superscripts()])),
            TextSpan(text: text),
          ]),
          style: readerTextStyle(settings, size: 16.5, weight: 400).copyWith(height: 1.45, color: pal.text),
        ),
      ),
    );
  }
}

class _Cell extends ConsumerWidget {
  const _Cell({required this.word, required this.hebrew, required this.latin, required this.onTap, this.lxx = false});
  final IlWord word;
  /// Септуагинта: под номером — из какого словаря он (Стронг, расширенный Стронг STEP Bible, собственный номер «Колоса»)
  final bool lxx;
  final bool hebrew;
  final bool latin;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = ref.watch(settingsProvider.select((s) => s.palette));
    final w = word;
    final tr = latin ? w.lemma : translit(w.text);
    return InkWell(
      borderRadius: BorderRadius.circular(8),
      onTap: w.strongs == null ? null : onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 35),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
          child: Directionality(
            textDirection: TextDirection.ltr,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.center, children: [
              Directionality(textDirection: hebrew ? TextDirection.rtl : TextDirection.ltr, child: Text(w.text, style: TextStyle(fontFamily: hebrew ? 'Noto Serif Hebrew' : null, fontSize: hebrew ? 24 : 21.6, height: 1.25, color: pal.text))),
              Text(tr.isEmpty ? ' ' : tr, style: TextStyle(fontSize: 12.48, color: pal.muted, fontStyle: FontStyle.italic)), // .il-tr
              Text(
                w.gloss.isEmpty ? ' ' : w.gloss,
                style: w.guess
                    ? TextStyle(fontSize: 14.72, color: pal.accent.withValues(alpha: 0.55), fontStyle: FontStyle.italic)
                    : TextStyle(fontSize: 14.72, fontWeight: FontWeight.w600, color: pal.accent),
              ),
              Text(w.num != null ? (w.num!.startsWith('L') ? w.num! : w.num!.substring(1)) : ' ', style: TextStyle(fontSize: 12.8, color: pal.muted, fontFeatures: const [FontFeature.tabularFigures()])),
            ]),
          ),
        ),
      ),
    );
  }
}


/// Выбор перевода подстрочника — строкой с меню: слева «Перевод», справа выбранное (как «Тип модуля» в библиотеке)
class _SourcePicker extends ConsumerWidget {
  const _SourcePicker({required this.value, required this.options, required this.onChanged});
  final String value;
  final List<(String, String)> options;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pal = ref.watch(settingsProvider.select((s) => s.palette));
    final label = options.where((o) => o.$1 == value).firstOrNull?.$2 ?? '';
    return Material(
      color: pal.panel,
      borderRadius: BorderRadius.circular(26),
      clipBehavior: Clip.antiAlias,
      child: PopupMenuButton<String>(
        tooltip: '',
        position: PopupMenuPosition.under,
        offset: const Offset(10000, 0), // меню — у правого края, под выбранным значением
        color: pal.panel,
        onSelected: (v) {
          if (v != value) onChanged(v);
        },
        itemBuilder: (_) => [
          for (final o in options)
            PopupMenuItem(
              value: o.$1,
              child: Row(children: [
                SizedBox(width: 28, child: o.$1 == value ? Icon(Icons.check, size: 18, color: pal.accent) : null),
                Text(o.$2, style: TextStyle(color: pal.text, fontSize: 16)),
              ]),
            ),
        ],
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 14, 14, 14),
          child: Row(children: [
            Text(t('Перевод'), style: TextStyle(color: pal.text, fontSize: 16.5)),
            const Spacer(),
            Text(label, style: TextStyle(color: pal.accent, fontSize: 16.5)),
            const SizedBox(width: 4),
            Icon(Icons.unfold_more, size: 20, color: pal.accent),
          ]),
        ),
      ),
    );
  }
}

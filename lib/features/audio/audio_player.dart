// Раскрытый проигрыватель на весь экран (AudioPlayer.jsx): сверху ручка и название главы; в центре — стихи главы
// крупно, как слова песни в Apple Music: звучащий стих — у верха, чёткий; остальные на 10 % меньше, бледнее и размыты.
// Сменился стих — строки уезжают вверх стопкой, одна за другой. Человек листает пальцем — размытие снимается и текст
// сам не едет, пока он не нажмёт на стих (или кнопки, перемотку). Длинный стих набирается мельче — целиком на экране.
// Нажатие на стих — запись идёт с начала этого стиха. Ниже — перемотка, ⏮ ▶/⏸ ⏭, громкость, скорость, таймер сна,
// скачивание книги, закрытие. Закрывается свайпом вниз за шапку или стрелкой вниз.
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'dart:ui' as ui;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:scrollable_positioned_list/scrollable_positioned_list.dart';

import '../../core/apibible.dart';
import '../../core/bible.dart';
import '../../core/books.dart';
import '../../core/i18n.dart';
import '../../core/markup.dart';
import '../../core/modules.dart';
import '../../core/settings.dart';
import '../../ui/kit.dart';
import 'audio_bar.dart';
import 'audio_download.dart';
import 'audio_engine.dart';
import 'audio_logic.dart';
import '../shell/library_sheet.dart' show langChips, langName, langRank;
import '../shell/sheet.dart' show EdgeBuzz;
import '../../ui/ios_style.dart';

bool _open = false;

void openAudioPlayer(BuildContext context) {
  if (_open) return;
  _open = true;
  // нижние вкладки остаются поверх проигрывателя (его кнопки — над ними); нажатие на вкладку закрывает его
  Navigator.of(context, rootNavigator: true)
      .push(PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 300),
        reverseTransitionDuration: const Duration(milliseconds: 260),
        pageBuilder: (_, _, _) => const AudioPlayerPage(),
        transitionsBuilder: (_, anim, _, child) =>
            SlideTransition(position: Tween(begin: const Offset(0, 1), end: Offset.zero).chain(CurveTween(curve: Curves.easeOutCubic)).animate(anim), child: child),
      ))
      .whenComplete(() => _open = false);
}

/// Звучащий стих стоит на этой высоте от верха области слов — над ним виден хвост прошлого
const _topGap = 62.0;

/// Стопка: сколько длится движение одной строки и насколько каждая следующая отстаёт
const _lagMs = 550, _lagStep = 50, _lagMaxDelay = 360;

class AudioPlayerPage extends ConsumerStatefulWidget {
  const AudioPlayerPage({super.key});
  @override
  ConsumerState<AudioPlayerPage> createState() => _AudioPlayerPageState();
}

class _AudioPlayerPageState extends ConsumerState<AudioPlayerPage> with SingleTickerProviderStateMixin {
  final _sc = ItemScrollController();
  final _positions = ItemPositionsListener.create();
  late final AnimationController _cascade = AnimationController(vsync: this, duration: const Duration(milliseconds: _lagMs + _lagMaxDelay));
  /// стопка: на сколько строки ещё не доехали и с какой строки начинается задержка
  double _lag = 0;
  int _lagFrom = 0;
  double _viewH = 0;
  double _align = 0.12;
  final Map<String, double> _fonts = {};
  AudioState? _prev;
  final _e = AudioEngine.I;
  /// номер стиха, текст без разметки, исходный текст (для подстрочника)
  List<(int, String, String)> _verses = const [];
  bool _il = false;
  /// перевод текста, выбранный в проигрывателе (на всё время работы приложения); нет в нём книги — текст самой записи
  static String? _textPick;
  String _versesKey = '';
  String _names = '';
  String _namesKey = '';
  bool _manual = false;
  int _lastActive = -2;
  bool _placed = false;
  double _drag = 0;

  @override
  void initState() {
    super.initState();
    _e.state.addListener(_onState);
  }

  @override
  void dispose() {
    _e.state.removeListener(_onState);
    _cascade.dispose();
    super.dispose();
  }

  void _onState() {
    final a = _e.s;
    if (!a.canExpand) {
      // Запись выключили — сворачиваем
      if (mounted && Navigator.of(context).canPop()) Navigator.of(context).pop();
      return;
    }
    // двигают только громкость — перерисовывается один ползунок, а не весь экран
    final p = _prev;
    _prev = a;
    if (p != null && _onlyVolume(p, a)) return;
    if (mounted) setState(() {});
  }

  bool _onlyVolume(AudioState p, AudioState a) =>
      p.volume != a.volume &&
      p.active == a.active &&
      p.playing == a.playing &&
      p.loading == a.loading &&
      p.pane == a.pane &&
      p.moduleId == a.moduleId &&
      p.ref == a.ref &&
      p.source == a.source &&
      p.rate == a.rate &&
      p.sleep == a.sleep &&
      p.error == a.error &&
      p.follow == a.follow;

  static bool _hasBook(String? id, String book) =>
      id != null && ModuleStore.instance.get(id) != null && bookList(id).any((b) => b['id'] == book);

  /// Перевод текста: выбранный в проигрывателе, если в нём есть звучащая книга; иначе — перевод самой записи
  String _textOf(AudioState a) => _hasBook(_textPick, a.ref!.book) ? _textPick! : a.moduleId!;

  void _loadVerses(AudioState a) {
    final r = a.ref!;
    final id = _textOf(a);
    final key = '$id|${r.book}.${r.chapter}';
    if (key == _versesKey) return;
    _versesKey = key;
    _lastActive = -2;
    // другой перевод или глава — на звучащий стих встаём сразу, без прокрутки
    _placed = false;
    final m = ModuleStore.instance.get(id);
    _il = m?.features['interlinear'] == true;
    // перевод по сети (API.Bible): главы ещё нет — загрузить, потом перечитать
    if (m?.meta['online'] != null && !hasChapter(id, r.book, r.chapter)) {
      _verses = const [];
      loadChapter(id, r.book, r.chapter).then((_) {
        if (mounted) setState(() => _versesKey = '');
      }, onError: (_) {});
      return;
    }
    try {
      _verses = [
        for (final it in loadBook(id, r.book).items)
          if (it.kind == ItemKind.verse && it.chapter == r.chapter) (it.verse, plainText(it.text), it.text),
      ];
    } catch (_) {
      _verses = const [];
    }
  }

  void _loadNames(AudioState a) {
    final key = '${_textOf(a)}|${a.source}';
    if (key == _namesKey) return;
    _namesKey = key;
    final bible = ModuleStore.instance.get(_textOf(a))?.name ?? '';
    final rec = ModuleStore.instance.get(a.source ?? '');
    _names = [bible, rec?.title ?? rec?.name ?? ''].where((x) => x.isNotEmpty).join(' · ');
  }

  void _toActive(int index, {bool smooth = true}) {
    if (!_sc.isAttached || index < 0) return;
    if (smooth && _placed) {
      _sc.scrollTo(index: index, alignment: _align, duration: const Duration(milliseconds: 500), curve: Curves.easeInOutCubic);
    } else {
      _sc.jumpTo(index: index, alignment: _align);
    }
    _placed = true;
  }

  /// Соседний стих: список встаёт на место сразу, а строки остаются, где были, и догоняют одна за другой
  void _follow(int from, int to) {
    if (!_sc.isAttached || to < 0) return;
    final pos = _positions.itemPositions.value.where((x) => x.index == to);
    if (!_placed || pos.isEmpty || _viewH <= 0) return _toActive(to);
    final d = (pos.first.itemLeadingEdge - _align) * _viewH;
    if (d.abs() < 0.5) return;
    if (d.abs() > _viewH * 1.2) return _toActive(to);
    _sc.jumpTo(index: to, alignment: _align);
    _lag = d;
    _lagFrom = from < 0 ? to : math.min(from, to);
    _cascade.forward(from: 0);
  }

  /// Сдвиг строки i в стопке: каждая следующая трогается чуть позже
  double _lagOf(int i) {
    if (_lag == 0 || !_cascade.isAnimating && _cascade.value >= 1) return 0;
    final delay = i > _lagFrom ? math.min(_lagMaxDelay, (i - _lagFrom) * _lagStep) : 0;
    final t = ((_cascade.value * (_lagMs + _lagMaxDelay) - delay) / _lagMs).clamp(0.0, 1.0);
    return _lag * (1 - Curves.easeOutCubic.transform(t));
  }

  /// Палец повёл текст — размытие снимается, текст сам не едет, пока не нажмут на стих
  void _userScroll() {
    if (!_manual) setState(() => _manual = true);
  }

  /// Человек сам выбрал место (стих, кнопки, перемотка) — снова следим за звучащим стихом
  void _endManual() {
    if (!_manual) return;
    setState(() => _manual = false);
    WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _toActive(_lastActive) : null);
  }

  /// Самый крупный кегль (до обычного), при котором стих целиком помещается под верхней строкой
  double _fit(String text, double fs, double w, double avail) {
    if (w < 60 || avail < 60) return fs;
    final k = '${w.round()}|${avail.round()}|${fs.round()}|$text';
    final hit = _fonts[k];
    if (hit != null) return hit;
    var f = fs;
    while (f > 15) {
      final tp = TextPainter(
        text: TextSpan(text: text, style: TextStyle(fontSize: f, fontWeight: FontWeight.w700, height: 1.3)),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: w);
      final h = tp.height;
      tp.dispose();
      if (h * 1.04 <= avail) break;
      f -= 2;
    }
    if (_fonts.length > 600) _fonts.clear();
    return _fonts[k] = f;
  }

  /// Подстрочник: самый крупный кегль (до 26), при котором все столбики стиха помещаются под верхней строкой
  double _fitIl(int number, String raw, double w, double avail) {
    if (w < 60 || avail < 60) return 20;
    final k = 'il|${w.round()}|${avail.round()}|$number|$raw';
    final hit = _fonts[k];
    if (hit != null) return hit;
    final cols = ilColumns(raw);
    var f = 26.0;
    while (f > 11) {
      if (ilHeight(number, cols, f, w) * 1.05 <= avail) break;
      f -= 1;
    }
    if (_fonts.length > 600) _fonts.clear();
    return _fonts[k] = f;
  }

  /// Выбор перевода текста: все переводы, где есть звучащая книга (и подстрочники, и читаемые по сети), по языкам;
  /// сверху — плашки языков, чтобы оставить один
  void _openText(AudioState a, Palette pal) {
    final book = a.ref!.book;
    // как выбор перевода в читалке: основной (★) — первым, подстрочники — внизу; без звучащей книги — бледные, в конце
    final primary = ref.read(settingsProvider).get<String>('primaryModule');
    final list = ModuleStore.instance.bibles.where((m) => m.features['helper'] != true).toList();
    final top = list.indexWhere((m) => m.id == primary);
    if (top > 0) list.insert(0, list.removeAt(top));
    final ordered = [...list.where((m) => m.features['interlinear'] != true), ...list.where((m) => m.features['interlinear'] == true)];
    final all = [...ordered.where((m) => _hasBook(m.id, book)), ...ordered.where((m) => !_hasBook(m.id, book))];
    final langs = {for (final m in all) m.language}.toList()..sort((x, y) => langRank(x).compareTo(langRank(y)));
    final current = _textOf(a);
    String? lang;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: pal.panel,
      barrierColor: pal.text.withValues(alpha: 0.18),
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: 560),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final shown = [for (final l in langs) if (lang == null || l == lang) l];
          final prim = ref.read(settingsProvider).get<String>('primaryModule'); // звёздочка нажата — сразу видно
          return SizedBox(
            height: MediaQuery.sizeOf(ctx).height * 0.7,
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(t('Перевод текста'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: pal.text)),
              ),
              if (langs.length > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Wrap(spacing: 6, runSpacing: 6, children: langChips(ctx, pal, codes: langs, value: lang, allValue: null, allLabel: t('Все'), name: langName, onChanged: (v) => set(() => lang = v), compact: true)),
                ),
              Expanded(
                child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
                  for (final l in shown) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 4),
                      child: Text(langName(l), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: pal.muted)),
                    ),
                    for (final m in all.where((m) => m.language == l))
                      ListTile(
                        enabled: _hasBook(m.id, book),
                        onTap: () {
                          Navigator.of(ctx).pop();
                          setState(() => _textPick = m.id);
                        },
                        title: Text(m.name, style: TextStyle(fontWeight: FontWeight.w700, color: _hasBook(m.id, book) ? pal.text : pal.muted)),
                        subtitle: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          if (m.features['interlinear'] == true || m.meta['online'] != null)
                            Container(
                              margin: const EdgeInsets.only(top: 3, bottom: 2),
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(color: pal.accent.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(99)),
                              child: Text(m.features['interlinear'] == true ? t('Подстрочник') : t('По сети'), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: pal.accent)),
                            ),
                          if (m.title != m.name) Text(m.title, style: TextStyle(fontSize: 13, color: pal.muted)),
                          if (!_hasBook(m.id, book)) Text(t('Нет этой книги'), style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: pal.muted)),
                        ]),
                        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                          if (m.id == current) Icon(Icons.check_rounded, color: pal.accent),
                          // основной перевод — как в выборе перевода в читалке
                          IconButton(
                            tooltip: m.id == prim ? t('Основной перевод') : t('Сделать основным'),
                            onPressed: m.id == prim ? null : () => set(() => ref.read(settingsProvider.notifier).set({'primaryModule': m.id})),
                            icon: Icon(m.id == prim ? Icons.star_rounded : Icons.star_outline_rounded, color: m.id == prim ? pal.accent : pal.muted),
                          ),
                        ]),
                      ),
                  ],
                ]),
              ),
            ]),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final a = _e.s;
    if (!a.canExpand) return const SizedBox.shrink();
    final pal = ref.watch(settingsProvider).palette;
    _loadVerses(a);
    _loadNames(a);
    final r = a.ref!;
    final active = _verses.indexWhere((v) => v.$1 == r.verse);
    if (active != _lastActive) {
      final old = _lastActive;
      _lastActive = active;
      if (!_manual) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? _follow(old, active) : null);
    }
    final title = '${Books.instance.meta(r.book).name} ${r.chapter}';
    final bg = pal.bg;
    final top = Color.lerp(bg, pal.accent, 0.22)!, mid = Color.lerp(bg, pal.accent, 0.08)!;
    return Transform.translate(
      offset: Offset(0, _drag),
      child: Scaffold(
        backgroundColor: bg,
        body: Container(
          decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [top, mid, bg], stops: const [0, 0.42, 1])),
          child: SafeArea(
            child: Column(children: [
              // Шапка: ручка, свернуть, название главы. Свайп вниз за шапку закрывает
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragUpdate: (d) => setState(() => _drag = (_drag + d.delta.dy).clamp(0, 600)),
                onVerticalDragEnd: (d) {
                  final close = _drag > 110 || (d.primaryVelocity ?? 0) > 700;
                  setState(() => _drag = 0);
                  if (close) Navigator.of(context).pop();
                },
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 2),
                  child: Column(children: [
                    Container(width: 42, height: 5, margin: const EdgeInsets.only(top: 2, bottom: 6), decoration: BoxDecoration(color: pal.text.withValues(alpha: 0.28), borderRadius: BorderRadius.circular(3))),
                    // .ap-head-row: промежуток 8; .ap-title: колонка по центру, промежуток 2
                    Row(children: [
                      Semantics(
                        button: true,
                        label: t('Свернуть проигрыватель'),
                        child: InkResponse(
                          onTap: () => Navigator.of(context).pop(),
                          child: Container(width: 44, height: 44, decoration: BoxDecoration(shape: BoxShape.circle, color: pal.text.withValues(alpha: 0.08)), child: AIcon(ico(LucideIcons.chevronDown), size: 26, color: pal.text)),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(spacing: 2, children: [
                          Text(title, textAlign: TextAlign.center, style: TextStyle(fontSize: 17.6, fontWeight: FontWeight.w700, color: pal.text, height: 1.25)),
                          if (_names.isNotEmpty) Text(_names, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.8, color: pal.muted, height: 1.3)),
                        ]),
                      ),
                      const SizedBox(width: 8),
                      const SizedBox(width: 44),
                    ]),
                  ]),
                ),
              ),
              Expanded(child: _lyrics(pal, active, r)),
              _controls(a, pal, r),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _lyrics(Palette pal, int active, VerseRef r) {
    final w = MediaQuery.sizeOf(context).width;
    final fs = (w * 0.056).clamp(20.8, 29.6).toDouble();
    return LayoutBuilder(builder: (context, box) {
      _viewH = box.maxHeight;
      _align = (_topGap / math.max(1, box.maxHeight)).clamp(0.04, 0.3);
      // текст строки: поля списка 18 и строки 10 с каждой стороны
      final textW = math.min(640.0, box.maxWidth - 56);
      // снизу текст затухает (последние 16 %) — стих должен кончаться выше
      final avail = box.maxHeight * 0.84 - _topGap - 8;
      return ShaderMask(
        blendMode: BlendMode.dstIn,
        shaderCallback: (rect) => const LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black, Colors.black, Colors.transparent], stops: [0, 0.1, 0.84, 1]).createShader(rect),
        child: NotificationListener<UserScrollNotification>(
          onNotification: (n) {
            if (n.direction != ScrollDirection.idle) _userScroll();
            return false;
          },
          child: ScrollablePositionedList.builder(
            itemScrollController: _sc,
            itemPositionsListener: _positions,
            initialScrollIndex: active < 0 ? 0 : active,
            initialAlignment: _align,
            padding: EdgeInsets.only(top: _topGap, bottom: box.maxHeight, left: 18, right: 18),
            itemCount: _verses.length,
            itemBuilder: (_, i) {
              final d = active < 0 ? 4 : (i - active).abs().clamp(0, 4);
              final line = _VerseLine(
                number: _verses[i].$1,
                text: _verses[i].$2,
                columns: _il ? ilColumns(_verses[i].$3) : null,
                d: d,
                manual: _manual,
                fontSize: _il ? _fitIl(_verses[i].$1, _verses[i].$3, textW, avail) : _fit('${_verses[i].$1} ${_verses[i].$2}', fs, textW, avail),
                pal: pal,
                onTap: () {
                  if (i == active) return _endManual();
                  setState(() => _manual = false);
                  _e.playVerse(VerseRef(r.book, r.chapter, _verses[i].$1));
                },
              );
              return AnimatedBuilder(
                animation: _cascade,
                child: line,
                builder: (_, child) => Transform.translate(offset: Offset(0, _lagOf(i)), child: child),
              );
            },
          ),
        ),
      );
    });
  }

  Widget _controls(AudioState a, Palette pal, VerseRef r) {
    final left = sleepLeftMinutes(a.sleep);
    final sleepLabel = a.sleep == null ? t('Выкл') : a.sleep!.kind == 'chapter' ? t('Конец главы') : t('{n} мин', {'n': '${left ?? a.sleep!.minutes}'});
    // .ap-controls: промежуток 10 (14 при высоте окна от 760 px), поля 4 22 max(22, нижний отступ − 8);
    // есть нижние вкладки — кнопки над ними
    final gap = MediaQuery.sizeOf(context).height >= 760 ? 14.0 : 10.0;
    final bottom = tabBarInset.value > 0 ? tabBarInset.value + 6 : math.max(22.0, MediaQuery.paddingOf(context).bottom - 8);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560),
        child: Padding(
          padding: EdgeInsets.fromLTRB(22, 4, 22, bottom),
          child: Column(mainAxisSize: MainAxisSize.min, spacing: gap, children: [
            if (a.error != null) Text(a.error!, textAlign: TextAlign.center, style: const TextStyle(fontSize: 13.4, color: _danger)),
            DownloadNote(pal: pal, center: true, border: false, gap: gap),
            // перевод текста: все переводы книги, в том числе подстрочники, с выбором языка
            _ApChip(
              onTap: () => _openText(a, pal),
              label: '${t('Перевод текста')}: ${ModuleStore.instance.get(_textOf(a))?.name ?? ''}',
              pal: pal,
              child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
                AIcon(ico(LucideIcons.alignLeft), size: 16, color: pal.text),
                Flexible(child: Text(ModuleStore.instance.get(_textOf(a))?.name ?? '', maxLines: 1, overflow: TextOverflow.ellipsis)),
                AIcon(ico(LucideIcons.chevronsUpDown), size: 14, color: pal.muted),
              ]),
            ),
            // Перемотка
            _Progress(pal: pal, onEnd: _endManual),
            // .ap-transport: промежуток 28; .ap-btn 60×60 (значок 30), .ap-play 78×78 (значок 34)
            Row(mainAxisAlignment: MainAxisAlignment.center, spacing: 28, children: [
              _big(Icons.skip_previous_rounded, 38, () {
                _endManual();
                _e.stepVerse(-1);
              }, pal, t('Предыдущий стих')),
              Container(
                decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: [BoxShadow(color: pal.accent.withValues(alpha: 0.38), blurRadius: 26, offset: const Offset(0, 8))]),
                child: audioPlayButton(a, pal, 78, iconSize: 34),
              ),
              _big(Icons.skip_next_rounded, 38, () {
                _endManual();
                _e.stepVerse(1);
              }, pal, t('Следующий стих')),
            ]),
            // Громкость (.ap-volume: промежуток 10, значки 18)
            _VolumeRow(pal: pal),
            // .ap-extras: между краями, промежуток 8
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, spacing: 8, children: [
              _ApChip(
                onTap: () {
                  final i = rates.indexOf(a.rate);
                  _e.setRate(rates[(i + 1) % rates.length]);
                },
                label: '${t('Скорость')}: ${rateText(a.rate)}',
                pal: pal,
                child: Text(rateText(a.rate)),
              ),
              _ApChip(
                onTap: () => _openSleep(a, pal),
                on: a.sleep != null,
                label: '${t('Таймер сна')}: $sleepLabel',
                pal: pal,
                child: Row(mainAxisSize: MainAxisSize.min, spacing: 6, children: [
                  AIcon(ico(LucideIcons.moon), size: 16, color: a.sleep != null ? pal.accent : pal.text),
                  if (a.sleep != null) Text(sleepLabel),
                ]),
              ),
              if (a.source != null) DownloadButton(audioId: a.source!, book: r.book, size: 20, pal: pal),
              InkResponse(
                onTap: _e.stop,
                radius: 24,
                child: SizedBox(width: 40, height: 40, child: AIcon(ico(LucideIcons.x), size: 20, color: pal.text, semanticLabel: t('Закрыть аудио'))),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _big(IconData i, double size, VoidCallback f, Palette pal, String label) => Semantics(
        button: true,
        label: label,
        child: InkResponse(onTap: f, radius: 36, child: SizedBox(width: 60, height: 60, child: Icon(i, size: size, color: pal.text))),
      );

  void _openSleep(AudioState a, Palette pal) {
    // Свой нижний лист, как .sp-layer/.sp: затемнение text 18 %, скругление 28, ширина до 560, без шапки и крестика
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: pal.panel,
      barrierColor: pal.text.withValues(alpha: 0.18),
      isScrollControlled: true,
      showDragHandle: false,
      constraints: const BoxConstraints(maxWidth: 560),
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => SleepPicker(initial: a.sleep?.minutes ?? 15, active: a.sleep != null, pal: pal),
    );
  }
}

const _danger = Color(0xFFB4412F); // --danger

/// .ap-chip: стеклянная пилюля от 54×38 (как liquid glass на iPhone): размытый фон под ней, светлый блик по краю;
/// под пальцем чуть набухает и светлеет; включённая — подкрашена акцентом
class _ApChip extends StatefulWidget {
  const _ApChip({required this.child, required this.onTap, required this.pal, this.on = false, this.label});
  final Widget child;
  final VoidCallback onTap;
  final Palette pal;
  final bool on;
  final String? label;
  @override
  State<_ApChip> createState() => _ApChipState();
}

class _ApChipState extends State<_ApChip> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final pal = widget.pal;
    return Semantics(
      button: true,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _down ? 1.07 : 1,
          duration: Duration(milliseconds: _down ? 120 : 320),
          curve: _down ? Curves.easeOut : Curves.elasticOut,
          // включённая — стекло и надпись перетекают в цвет акцента
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: widget.on ? 1.0 : 0.0),
            duration: const Duration(milliseconds: 240),
            curve: Curves.fastOutSlowIn,
            child: widget.child,
            builder: (context, v, child) => ClipRRect(
              borderRadius: BorderRadius.circular(999),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  constraints: const BoxConstraints(minWidth: 54, minHeight: 38),
                  padding: const EdgeInsets.symmetric(horizontal: 13),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: Colors.white.withValues(alpha: _down ? 0.5 : 0.32), width: 0.8),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Color.lerp(pal.panel, pal.accent, 0.18 * v)!.withValues(alpha: _down ? 0.62 : 0.5),
                        Color.lerp(pal.panel, pal.accent, 0.18 * v)!.withValues(alpha: _down ? 0.42 : 0.3),
                      ],
                    ),
                  ),
                  child: DefaultTextStyle.merge(
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.1, color: Color.lerp(pal.text, pal.accent, v), fontFeatures: const [ui.FontFeature.tabularFigures()]),
                    child: child!,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Столбик подстрочника: значение и слово оригинала (у Вульгаты оригинал сверху); слово без разметки — одна строка
typedef IlColumn = ({String gloss, String? orig, bool origFirst});

final _ilWordRe = RegExp(r"[\p{L}\p{M}]+(?:[-’'][\p{L}\p{M}]+)*", unicode: true);
final _greekRe = RegExp(r'[Ͱ-Ͽἀ-῿]');

List<IlColumn> ilColumns(String raw) => [
      for (final t in parseVerse(raw))
        if (t.orig != null)
          (gloss: t.text.trim() == '·' ? ' ' : t.text, orig: t.orig, origFirst: t.strongs.isEmpty && !_greekRe.hasMatch(t.orig!))
        else
          for (final m in _ilWordRe.allMatches(t.text)) (gloss: m.group(0)!, orig: null, origFirst: false),
    ];

TextStyle _ilGloss(double f, Color c) => TextStyle(fontSize: f, fontWeight: FontWeight.w700, height: 1.2, color: c);
TextStyle _ilOrig(double f, Color c) => TextStyle(fontSize: f, fontFamily: 'serif', fontFamilyFallback: const ['Georgia', 'Times New Roman'], height: 1.2, color: c);

/// Высота стиха-подстрочника при кегле f и ширине w — та же раскладка, что у Wrap в строке проигрывателя
double ilHeight(int number, List<IlColumn> cols, double f, double w) {
  Size measure(String s, TextStyle st) {
    final tp = TextPainter(text: TextSpan(text: s, style: st), textDirection: TextDirection.ltr)..layout();
    final out = tp.size;
    tp.dispose();
    return out;
  }

  final items = <Size>[measure('$number', TextStyle(fontSize: f * 0.6, fontWeight: FontWeight.w700, height: 1)) + const Offset(2, 0)];
  for (final c in cols) {
    final top = measure(c.origFirst ? c.orig! : c.gloss, c.origFirst ? _ilOrig(f, Colors.white) : _ilGloss(f, Colors.white));
    final bottom = c.orig == null ? null : measure(c.origFirst ? c.gloss : c.orig!, c.origFirst ? _ilGloss(f * 0.78, Colors.white) : _ilOrig(f * 0.78, Colors.white));
    items.add(Size(math.max(top.width, bottom?.width ?? 0) + 4, top.height + (bottom == null ? 0 : bottom.height + 1)));
  }
  const hs = 6.0;
  final vs = f * 0.5;
  var total = 0.0, lineW = 0.0, lineH = 0.0, lines = 0;
  for (final s in items) {
    if (lineW > 0 && lineW + hs + s.width > w) {
      total += lineH;
      lines++;
      lineW = s.width;
      lineH = s.height;
    } else {
      lineW += (lineW == 0 ? 0 : hs) + s.width;
      lineH = math.max(lineH, s.height);
    }
  }
  return total + lineH + vs * lines;
}

/// Одна строка стиха в «караоке» (.ap-verse): чем дальше от звучащего, тем бледнее и размытее
class _VerseLine extends StatelessWidget {
  const _VerseLine({required this.number, required this.text, this.columns, required this.d, required this.manual, required this.fontSize, required this.pal, required this.onTap});
  final int number, d;
  final String text;
  /// подстрочник: столбики «значение / оригинал» вместо сплошного текста
  final List<IlColumn>? columns;
  final bool manual;
  final double fontSize;
  final Palette pal;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    const op = [1.0, 0.5, 0.32, 0.22, 0.15];
    final opacity = manual ? (d == 0 ? 1.0 : 0.62) : op[d];
    // text-shadow: 0 0 4/6/8/9 px при прозрачном тексте — это размытие с σ = радиус / 2
    final sigma = manual || d == 0 ? 0.0 : [0.0, 2.0, 3.0, 3.6, 4.0][d];
    // поля вокруг текста — размытию есть куда растечься, края не срезаются
    final cols = columns;
    Widget child = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      child: cols != null
          ? Wrap(spacing: 6, runSpacing: fontSize * 0.5, children: [
              Padding(padding: const EdgeInsets.only(right: 2), child: Text('$number', style: TextStyle(fontSize: fontSize * 0.6, fontWeight: FontWeight.w700, color: pal.accent, height: 1))),
              for (final c in cols)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, spacing: 1, children: [
                    Text(c.origFirst ? c.orig! : c.gloss, style: c.origFirst ? _ilOrig(fontSize, pal.text) : _ilGloss(fontSize, pal.text)),
                    if (c.orig != null)
                      Text(c.origFirst ? c.gloss : c.orig!, style: c.origFirst ? _ilGloss(fontSize * 0.78, pal.muted) : _ilOrig(fontSize * 0.78, pal.muted)),
                  ]),
                ),
            ])
          : Text.rich(
        TextSpan(children: [
          // .ap-vn: .5em, отступ справа .35em от собственного кегля, цвет accent
          WidgetSpan(alignment: PlaceholderAlignment.top, child: Padding(padding: EdgeInsets.only(right: fontSize * 0.5 * 0.35), child: Text('$number', style: TextStyle(fontSize: fontSize * 0.5, fontWeight: FontWeight.w700, color: pal.accent, height: 1)))),
          TextSpan(text: text),
        ]),
        style: TextStyle(fontSize: fontSize, fontWeight: FontWeight.w700, height: 1.3, color: pal.text),
      ),
    );
    // размытие меняется плавно вместе с движением строк (раньше у соседних стихов оно перескакивало)
    child = TweenAnimationBuilder<double>(
      tween: Tween(end: sigma),
      duration: Duration(milliseconds: manual ? 220 : 600),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (_, s, c) => s > 0.05 ? ImageFiltered(imageFilter: ui.ImageFilter.blur(sigmaX: s, sigmaY: s, tileMode: TileMode.decal), child: c) : c!,
    );
    final ms = Duration(milliseconds: manual ? 220 : 600);
    return Semantics(
      button: true,
      selected: d == 0,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: AnimatedOpacity(
          duration: ms,
          opacity: opacity,
          // не звучит — на 10 % меньше (от левого верхнего угла: текст не прыгает), зазвучал — вырастает до полного
          child: AnimatedScale(
            duration: ms,
            curve: Curves.easeOutCubic,
            scale: d == 0 ? 1 : 0.9,
            alignment: Alignment.topLeft,
            child: Align(alignment: Alignment.centerLeft, child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 640), child: child)),
          ),
        ),
      ),
    );
  }
}

/// Перемотка: ползунок и время по бокам; пока палец на ползунке, время ярче. Запись перематывается, когда палец отпустили
class _Progress extends StatefulWidget {
  const _Progress({required this.pal, required this.onEnd});
  final Palette pal;
  final VoidCallback onEnd;
  @override
  State<_Progress> createState() => _ProgressState();
}

class _ProgressState extends State<_Progress> {
  final _e = AudioEngine.I;
  double? _seek;
  bool _held = false;
  double _stretch = 0;

  @override
  Widget build(BuildContext context) {
    final pal = widget.pal;
    return ValueListenableBuilder<TimeSnap>(
      valueListenable: _e.time,
      builder: (_, tm, _) {
        final len = tm.len;
        final pos = (_seek ?? tm.pos).clamp(0, len > 0 ? len : 1).toDouble();
        final style = TextStyle(fontSize: 12.5, color: _held ? pal.text : pal.muted, fontFeatures: const [ui.FontFeature.tabularFigures()]);
        return Column(children: [
          _SlimBar(
            value: len > 0 ? pos / len : 0,
            pal: pal,
            label: t('Место в записи'),
            valueText: t('{cur} из {total}', {'cur': clock(pos), 'total': clock(len)}),
            onHold: (h) => setState(() => _held = h),
            onStretch: (st) => setState(() => _stretch = st),
            onChanged: len > 0 ? (v) => setState(() => _seek = v * len) : null,
            onEnd: (v) {
              _e.seekChapter(v * len);
              widget.onEnd();
              // пока запись не дошла до нового места, ползунок стоит там, куда его отпустили
              Future.delayed(const Duration(milliseconds: 500), () {
                if (mounted && !_held) setState(() => _seek = null);
              });
            },
          ),
          // время под полосой: пока палец на ней — крупнее и ярче, расходится вместе с полосой, за край — едет за ней
          _Grow(
            held: _held,
            stretch: _stretch,
            builder: (k, gx, st) => Padding(
              padding: EdgeInsets.only(top: 2 + 4 * k),
              child: AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 200),
                style: style,
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Transform.translate(offset: Offset(-gx + math.min(0, st), 0), child: Transform.scale(scale: 1 + 0.22 * k, alignment: Alignment.topLeft, child: Text(clock(pos)))),
                  Transform.translate(offset: Offset(gx + math.max(0, st), 0), child: Transform.scale(scale: 1 + 0.22 * k, alignment: Alignment.topRight, child: Text('−${clock((len - pos).clamp(0, double.infinity))}'))),
                ]),
              ),
            ),
          ),
        ]);
      },
    );
  }
}

/// Громкость: значки по бокам; пока палец на полосе — крупнее и расходятся вместе с ней. Свой слушатель: двигают
/// громкость — перерисовывается только этот ряд
class _VolumeRow extends StatefulWidget {
  const _VolumeRow({required this.pal});
  final Palette pal;
  @override
  State<_VolumeRow> createState() => _VolumeRowState();
}

class _VolumeRowState extends State<_VolumeRow> {
  bool _held = false;
  double _stretch = 0;

  @override
  Widget build(BuildContext context) {
    final pal = widget.pal;
    final e = AudioEngine.I;
    return _Grow(
      held: _held,
      stretch: _stretch,
      builder: (k, gx, st) => Row(spacing: 10, children: [
        Transform.translate(offset: Offset(-gx + math.min(0, st), 0), child: Transform.scale(scale: 1 + 0.25 * k, child: AIcon(ico(LucideIcons.volume1), size: 18, color: _held ? pal.text : pal.muted))),
        Expanded(
          child: ValueListenableBuilder<AudioState>(
            valueListenable: e.state,
            builder: (_, s, _) => _SlimBar(
              value: s.volume,
              pal: pal,
              label: t('Громкость'),
              valueText: '${(s.volume * 100).round()}%',
              onHold: (h) => setState(() => _held = h),
              onStretch: (st) => setState(() => _stretch = st),
              onChanged: (v) => e.setVolume(v),
            ),
          ),
        ),
        Transform.translate(offset: Offset(gx + math.max(0, st), 0), child: Transform.scale(scale: 1 + 0.25 * k, child: AIcon(ico(LucideIcons.volume2), size: 18, color: _held ? pal.text : pal.muted))),
      ]),
    );
  }
}

/// Поведение стеклянного ползунка iOS 26 (без самого стекла): палец лёг — пружинисто вырастает с лёгким отскоком,
/// отпустили — пружинит назад; растяжение за край идёт за пальцем без задержки, а после отпускания — пружиной
const _pressCurve = Curves.easeOutBack;
const _growMs = 380;
const _growX = 8.0;

class _Grow extends StatelessWidget {
  const _Grow({required this.held, required this.stretch, required this.builder});
  final bool held;
  final double stretch;
  final Widget Function(double k, double gx, double stretch) builder;
  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: held ? 1.0 : 0.0),
        duration: const Duration(milliseconds: _growMs),
        curve: _pressCurve,
        builder: (_, k, _) => TweenAnimationBuilder<double>(
          tween: Tween(end: stretch),
          duration: Duration(milliseconds: held ? 0 : 460),
          curve: Curves.elasticOut,
          builder: (_, st, _) => builder(k, _growX * k, st),
        ),
      );
}

/// Резинка: чем дальше палец за краем, тем меньше полоса за ним успевает (не больше ~28 px)
double _rubber(double x) {
  const d = 28.0;
  final r = d * (1 - 1 / (x.abs() / d * 0.8 + 1));
  return x < 0 ? -r : r;
}

/// Тонкий ползунок без бегунка, как в Apple Music, с поведением стеклянных ползунков iOS 26: палец лёг — полоса
/// пружинисто вырастает целиком (шире и толще); палец ушёл за край — тянется за ним резинкой и чуть сплющивается;
/// отпустили — пружинит назад. Место в строке то же (вокруг ничего не сдвигается). Палец ведёт от текущего значения
class _SlimBar extends StatefulWidget {
  const _SlimBar({required this.value, required this.pal, this.onChanged, this.onEnd, this.onHold, this.onStretch, this.label, this.valueText});
  final double value;
  final Palette pal;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onEnd;
  final ValueChanged<bool>? onHold;
  final ValueChanged<double>? onStretch;
  final String? label, valueText;
  @override
  State<_SlimBar> createState() => _SlimBarState();
}

class _SlimBarState extends State<_SlimBar> {
  double? _drag;
  double _start = 0, _dx = 0, _stretch = 0;
  bool _held = false;
  // дошёл до края — толчок, как у ползунков iOS
  EdgeBuzz _buzz = EdgeBuzz();

  void _hold(bool h) {
    if (_held == h) return;
    setState(() => _held = h);
    widget.onHold?.call(h);
  }

  void _end() {
    final v = _drag;
    setState(() {
      _drag = null;
      _stretch = 0;
    });
    widget.onStretch?.call(0);
    _hold(false);
    if (v != null) widget.onEnd?.call(v);
  }

  @override
  Widget build(BuildContext context) {
    final on = widget.onChanged != null;
    final pal = widget.pal;
    return Semantics(
      slider: true,
      label: widget.label,
      value: widget.valueText,
      child: LayoutBuilder(builder: (context, box) {
        final w = math.max(1.0, box.maxWidth);
        final v = (_drag ?? widget.value).clamp(0.0, 1.0);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          // палец лёг — полоса уже растёт (как стекло под пальцем), даже если ещё не повели
          onTapDown: on ? (_) => _hold(true) : null,
          onTapUp: on ? (_) => _end() : null,
          // касание забрал сдвиг по полосе — он и держит; забрала прокрутка — полоса возвращается
          onTapCancel: on
              ? () => WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && _drag == null) _hold(false);
                  })
              : null,
          onHorizontalDragStart: on
              ? (_) {
                  setState(() {
                    _start = widget.value.clamp(0.0, 1.0);
                    _dx = 0;
                    _drag = _start;
                    _buzz = EdgeBuzz(_start);
                  });
                  _hold(true);
                }
              : null,
          onHorizontalDragUpdate: on
              ? (d) {
                  _dx += d.delta.dx;
                  final raw = _start + _dx / w;
                  final over = raw > 1 ? (raw - 1) * w : (raw < 0 ? raw * w : 0.0);
                  final st = _rubber(over);
                  final nv = raw.clamp(0.0, 1.0);
                  _buzz.update(nv);
                  setState(() {
                    _drag = nv;
                    _stretch = st;
                  });
                  widget.onStretch?.call(st);
                  widget.onChanged!(nv);
                }
              : null,
          onHorizontalDragEnd: on ? (_) => _end() : null,
          onHorizontalDragCancel: on ? _end : null,
          child: SizedBox(
            height: 26,
            child: _Grow(
              held: _held,
              stretch: _stretch,
              builder: (k, grow, st) {
                final h = (6 + 8 * k) * (1 - math.min(0.3, st.abs() / 90));
                return Stack(clipBehavior: Clip.none, children: [
                  Positioned(
                    left: -grow + math.min(0, st),
                    right: -grow - math.max(0, st),
                    top: (26 - h) / 2,
                    height: h,
                    child: LayoutBuilder(
                      builder: (_, b) => Stack(children: [
                        Container(decoration: BoxDecoration(color: pal.text.withValues(alpha: 0.16 + 0.08 * k.clamp(0, 1)), borderRadius: BorderRadius.circular(h))),
                        Container(width: math.max(h, b.maxWidth * v), decoration: BoxDecoration(color: pal.accent, borderRadius: BorderRadius.circular(h))),
                      ]),
                    ),
                  ),
                ]);
              },
            ),
          ),
        );
      }),
    );
  }
}

// --- Таймер сна: лента минут, как у таймера в телефоне (.sp) -----------------------------------

const _spMax = 120; // минут на ленте
const _spStep = 12.0; // px на минуту

class SleepPicker extends StatefulWidget {
  const SleepPicker({super.key, required this.initial, required this.active, required this.pal});
  final int initial;
  final bool active;
  final Palette pal;
  @override
  State<SleepPicker> createState() => _SleepPickerState();
}

class _SleepPickerState extends State<SleepPicker> {
  late final ScrollController _c = ScrollController(initialScrollOffset: widget.initial * _spStep);
  late int _min = widget.initial;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _moveTo(int m) => _c.animateTo(m.clamp(0, _spMax) * _spStep, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);

  @override
  Widget build(BuildContext context) {
    final pal = widget.pal;
    final e = AudioEngine.I;
    final w = MediaQuery.sizeOf(context).width;
    final half = math.min(w, 560.0) / 2 - _spStep / 2;
    // .sp: поля 18 0 max(22, нижний отступ − 8); есть нижние вкладки — над ними
    final bottom = tabBarInset.value > 0 ? tabBarInset.value + 6 : math.max(22.0, MediaQuery.paddingOf(context).bottom - 8);
    final timeSize = (w * 0.13).clamp(41.6, 57.6).toDouble();
    return Padding(
      padding: EdgeInsets.fromLTRB(0, 18, 0, bottom),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Semantics(
          slider: true,
          label: t('Таймер сна'),
          value: t('{n} мин', {'n': '$_min'}),
          child: SizedBox(
            height: 88,
            child: Stack(alignment: Alignment.bottomCenter, children: [
              NotificationListener<ScrollNotification>(
                onNotification: (n) {
                  if (n is ScrollUpdateNotification || n is ScrollEndNotification) {
                    final m = (_c.offset / _spStep).round().clamp(0, _spMax);
                    if (m != _min) {
                      setState(() => _min = m);
                      HapticFeedback.selectionClick();
                    }
                    if (n is ScrollEndNotification && (_c.offset - m * _spStep).abs() > 0.5) _moveTo(m);
                  }
                  return false;
                },
                child: ShaderMask(
                  blendMode: BlendMode.dstIn,
                  shaderCallback: (r) => const LinearGradient(colors: [Colors.transparent, Colors.black, Colors.black, Colors.transparent], stops: [0, 0.18, 0.82, 1]).createShader(r),
                  child: ListView.builder(
                    controller: _c,
                    scrollDirection: Axis.horizontal,
                    itemExtent: _spStep,
                    padding: EdgeInsets.symmetric(horizontal: half),
                    itemCount: _spMax + 1,
                    itemBuilder: (_, m) => GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _moveTo(m),
                      child: Stack(alignment: Alignment.bottomCenter, clipBehavior: Clip.none, children: [
                        // .sp-tick: чёрточка 3×34 на 14 px выше нижнего края; кратные 5 — яркие, с числом
                        Container(width: 3, height: 34, margin: const EdgeInsets.only(bottom: 14), decoration: BoxDecoration(color: m % 5 == 0 ? pal.accent : pal.accent.withValues(alpha: 0.55), borderRadius: BorderRadius.circular(2))),
                        if (m % 5 == 0)
                          Positioned(bottom: 56, child: SizedBox(width: 40, child: Text('$m', textAlign: TextAlign.center, softWrap: false, overflow: TextOverflow.visible, style: TextStyle(fontSize: 16.8, fontWeight: FontWeight.w600, color: pal.accent, fontFeatures: const [ui.FontFeature.tabularFigures()])))),
                      ]),
                    ),
                  ),
                ),
              ),
              IgnorePointer(child: CustomPaint(size: const Size(16, 11), painter: _MarkPainter(pal.accent))),
            ]),
          ),
        ),
        // .sp-row: поля 8 22 0, промежуток 12
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 0),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, spacing: 12, children: [
            Opacity(
              opacity: _min == 0 ? 0.45 : 1,
              child: Material(
                color: mix(pal.accent, 0.16, pal.panel),
                shape: const StadiumBorder(),
                clipBehavior: Clip.antiAlias,
                child: InkWell(
                  onTap: _min == 0
                      ? null
                      : () {
                          e.setSleepMinutes(_min);
                          Navigator.pop(context);
                        },
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 48),
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    alignment: Alignment.center,
                    child: Text(t('Запустить таймер'), style: TextStyle(fontSize: 16.3, fontWeight: FontWeight.w700, color: pal.accent)),
                  ),
                ),
              ),
            ),
            // Крупный текст телефона (×1.3) не помещался рядом с кнопкой — время ужимается, а не вылезает за край
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(fmtMin(_min), style: TextStyle(fontSize: timeSize, fontWeight: FontWeight.w300, height: 1, letterSpacing: -0.02 * timeSize, color: pal.accent, fontFeatures: const [ui.FontFeature.tabularFigures()])),
              ),
            ),
          ]),
        ),
        // .sp-more: слева, перенос строк, отступ сверху 14
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 14, 22, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Wrap(spacing: 12, runSpacing: 12, children: [
              _SpChip(t('До конца главы'), pal, () {
                e.setSleepChapter();
                Navigator.pop(context);
              }),
              if (widget.active)
                _SpChip(t('Выключить таймер'), pal, () {
                  e.clearSleep();
                  Navigator.pop(context);
                }),
            ]),
          ),
        ),
      ]),
    );
  }
}

/// Кнопки под лентой — тот же .ap-chip, что в проигрывателе
class _SpChip extends StatelessWidget {
  const _SpChip(this.label, this.pal, this.onTap);
  final String label;
  final Palette pal;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => _ApChip(onTap: onTap, pal: pal, child: Text(label));
}

class _MarkPainter extends CustomPainter {
  _MarkPainter(this.color);
  final Color color;
  @override
  void paint(Canvas c, Size s) => c.drawPath(Path()..moveTo(s.width / 2, 0)..lineTo(s.width, s.height)..lineTo(0, s.height)..close(), Paint()..color = color);
  @override
  bool shouldRepaint(_MarkPainter o) => o.color != color;
}

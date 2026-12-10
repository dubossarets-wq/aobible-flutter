// Оформление в проповеди: выделить слова и нажать кнопку — в своём тексте и в стихе. Окно 400×830.
import 'dart:convert';
import 'dart:io';

import 'package:kolos/core/books.dart';
import 'package:kolos/core/i18n.dart';
import 'package:kolos/core/modules.dart';
import 'package:kolos/core/settings.dart';
import 'package:kolos/features/plans/ui_kit.dart' show showPage;
import 'package:kolos/features/sermons/rich_edit.dart';
import 'package:kolos/features/sermons/sermon_pdf.dart';
import 'package:kolos/features/sermons/sermon_store.dart';
import 'package:kolos/features/sermons/sermons_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';

class V {
  const V(this.name, this.theme);
  final String name, theme;
}

const variants = [V('светлая', 'light'), V('тёмная', 'dark')];
const full = 'Ибо так возлюбил Бог мир, что отдал Сына Своего Единородного';

late Directory root;
bool realFont = false;
late ProviderContainer c;

Future<void> loadRoboto() async {
  var d = File(Platform.resolvedExecutable).parent;
  for (var i = 0; i < 8; i++, d = d.parent) {
    final dir = Directory('${d.path}/artifacts/material_fonts');
    if (!dir.existsSync()) continue;
    final loader = FontLoader('Roboto');
    for (final f in ['regular', 'medium', 'bold']) {
      final file = File('${dir.path}/roboto-$f.ttf');
      if (file.existsSync()) loader.addFont(Future.value(ByteData.sublistView(file.readAsBytesSync())));
    }
    await loader.load();
    realFont = true;
    return;
  }
}

void makeBible(Directory dir) {
  final db = sqlite3.open('${dir.path}/rst-plus.db');
  db.execute('CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT)');
  db.execute('''
    CREATE TABLE verses(id INTEGER PRIMARY KEY, book TEXT NOT NULL, chapter INTEGER NOT NULL, verse INTEGER NOT NULL, text TEXT NOT NULL);
    CREATE TABLE headings(book TEXT, chapter INTEGER, verse INTEGER, text TEXT);
    CREATE TABLE xrefs(book TEXT, chapter INTEGER, verse INTEGER, refs TEXT);
    CREATE VIRTUAL TABLE verses_fts USING fts5(plain, content='', tokenize='unicode61 remove_diacritics 2');
  ''');
  db.execute('INSERT INTO verses VALUES (1, ?, 3, 16, ?)', ['John', full]);
  db.execute('INSERT INTO verses_fts(rowid, plain) VALUES (1, ?)', [full]);
  db.execute('CREATE INDEX verses_ref ON verses(book, chapter, verse)');
  db.execute('INSERT INTO meta VALUES (?, ?)', ['json', jsonEncode({'id': 'rst-plus', 'type': 'bible', 'name': 'РСТ+', 'title': 'Тест', 'language': 'ru', 'bookList': [{'id': 'John', 'name': 'John', 'short': 'John', 'chapters': 3}]})]);
  db.close();
}

Future<void> spin(WidgetTester tester, [int ms = 700]) async {
  for (var t = 0; t < ms; t += 100) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> tapTip(WidgetTester tester, String tip) async {
  final f = find.byTooltip(tip);
  expect(f, findsWidgets, reason: 'нет подсказки «$tip»');
  await tester.ensureVisible(f.first);
  await tester.pump();
  await tester.tap(f.first);
  await spin(tester, 300);
}

Future<void> tapText(WidgetTester tester, String text) async {
  final f = find.text(text);
  expect(f, findsWidgets, reason: 'нет «$text»');
  await tester.ensureVisible(f.first);
  await tester.pump();
  await tester.tap(f.first);
  await spin(tester, 300);
}

/// Нажать слово в тексте стиха блока (Text.rich со словами-ссылками) — по середине слова
Future<void> tapWord(WidgetTester tester, String word) async {
  final f = find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == full);
  final rt = tester.renderObject<RenderParagraph>(f.first);
  final i = full.indexOf(word);
  final boxes = rt.getBoxesForSelection(TextSelection(baseOffset: i, extentOffset: i + word.length));
  // настоящая мышь, как в Windows: нажатие по координатам слова
  final at = rt.localToGlobal(boxes.first.toRect().center);
  final g = await tester.createGesture(kind: PointerDeviceKind.mouse);
  await g.addPointer(location: at);
  await g.down(at);
  await g.up();
  await g.removePointer();
  await spin(tester, 200);
}

Future<void> boot(WidgetTester tester, V v, String? id) async {
  tester.view.physicalSize = const Size(400, 830);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  c = ProviderContainer();
  addTearDown(c.dispose);
  c.read(settingsProvider.notifier).set({'theme': v.theme});
  await tester.pumpWidget(UncontrolledProviderScope(
    container: c,
    child: MaterialApp(
      theme: ThemeData(brightness: v.theme == 'dark' ? Brightness.dark : Brightness.light, fontFamily: realFont ? 'Roboto' : null),
      home: Consumer(
        builder: (ctx, ref, _) => Scaffold(body: Center(child: GestureDetector(onTap: () => showPage(ctx, (_) => SermonsSheet(pane: 0, open: id), page: true), child: const Text('открыть')))),
      ),
    ),
  ));
  await tester.tap(find.text('открыть'));
  await spin(tester, 300);
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  await spin(tester, 600);
  expect(tester.takeException(), isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    root = Directory('${Directory.systemTemp.path}/aob_part_${DateTime.now().microsecondsSinceEpoch}')..createSync(recursive: true);
    final mods = Directory('${root.path}/modules')..createSync();
    makeBible(mods);
    await loadRoboto();
    await Books.load();
    await ModuleStore.initAt(mods);
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    await setLang('ru');
  });

  test('метки ↔ оформление: набор, выделение, списки', () {
    final c = RichController('Это **главное** и *тихое*');
    expect(c.text, 'Это главное и тихое');
    expect(c.marked, 'Это **главное** и *тихое*');
    // выделить кусок внутри жирного и добавить маркер — соседнее не теряется
    c.selection = const TextSelection(baseOffset: 4, extentOffset: 8);
    expect(c.isOn(kBold), true);
    c.toggle(kMark);
    expect(c.marked, 'Это **==глав==ное** и *тихое*');
    c.toggle(kMark);
    expect(c.marked, 'Это **главное** и *тихое*');
    // новые буквы продолжают оформление слева
    c.value = const TextEditingValue(text: 'Это главное! и тихое', selection: TextSelection.collapsed(offset: 12));
    expect(c.marked, 'Это **главное!** и *тихое*');
    // список: оформление строк сохраняется, метка — без него
    final l = RichController('**раз**\nдва');
    l.selection = const TextSelection(baseOffset: 0, extentOffset: 7);
    l.toggleList(true);
    expect(l.marked, '• **раз**\n• два');
    l.selection = TextSelection(baseOffset: 0, extentOffset: l.text.length);
    l.toggleList(true);
    expect(l.marked, '**раз**\nдва');
    // то, что читает iPhone: жирный курсив
    final bi = RichController('слово');
    bi.selection = const TextSelection(baseOffset: 0, extentOffset: 5);
    bi.toggle(kBold);
    bi.toggle(kItalic);
    expect([for (final p in fmtParts(bi.marked)) (p.t, p.b, p.i)], [('слово', true, true)]);
  });

  testWidgets('свой текст: долгое нажатие выделяет слово, «Курсив» оформляет без видимых меток', (tester) async {
    final tmp = ProviderContainer();
    final id = tmp.read(sermonsProvider.notifier).create('Любовь');
    tmp.read(sermonsProvider.notifier).updateBlock(id, tmp.read(sermonsProvider.notifier).addTextBlock(id), {'text': 'Бог есть любовь'});
    tmp.dispose();
    await boot(tester, variants.first, id);
    final store = c.read(sermonsProvider.notifier);
    Block blk() => blocksOf(store.byId(id)!).first;
    await tester.tap(find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == 'Бог есть любовь').first);
    await spin(tester, 400);
    final ed = find.byWidgetPredicate((w) => w is EditableText && w.controller is RichController);
    expect(ed, findsOneWidget);
    final state = tester.state<EditableTextState>(ed);
    expect(sermonEditing.value, blk()['id'], reason: 'пока поле открыто, блок не перетаскивается');
    // долгое нажатие на первое слово
    final at = state.renderEditable.localToGlobal(state.renderEditable.getLocalRectForCaret(const TextPosition(offset: 1)).center);
    await tester.longPressAt(at);
    await spin(tester, 600);
    final sel = state.textEditingValue.selection;
    expect(sel.textInside(state.textEditingValue.text), 'Бог', reason: 'долгое нажатие выделяет слово');
    await tapTip(tester, 'Курсив');
    expect(blk()['text'], '*Бог* есть любовь');
    expect(state.textEditingValue.text, 'Бог есть любовь');
    await tapTip(tester, 'Подчёркнутый');
    expect(plainFmt('${blk()['text']}'), 'Бог есть любовь');
    expect(fmtParts('${blk()['text']}').first.u, true);
    expect(fmtParts('${blk()['text']}').first.i, true);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await spin(tester, 200);
  });

  testWidgets('стих: нажать, выделить слово, «Жирный», «Готово»', (tester) async {
    final tmp = ProviderContainer();
    final id = tmp.read(sermonsProvider.notifier).create('Любовь');
    tmp.read(sermonsProvider.notifier).addVerses(id, [const VerseItem('John', 3, 16, full)], 'rst-plus');
    tmp.dispose();
    await boot(tester, variants.first, id);
    final store = c.read(sermonsProvider.notifier);
    Block blk() => blocksOf(store.byId(id)!).first;
    await tester.tap(find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == full).first);
    await spin(tester, 500);
    final ed = find.byWidgetPredicate((w) => w is EditableText && w.controller is RichController);
    expect(ed, findsOneWidget);
    expect(tester.widget<EditableText>(ed).readOnly, true, reason: 'текст стиха не правится');
    expect(find.text('Зажмите слово и выделите, что оформить.'), findsOneWidget);
    final state = tester.state<EditableTextState>(ed);
    final i = full.indexOf('возлюбил');
    final at = state.renderEditable.localToGlobal(state.renderEditable.getLocalRectForCaret(TextPosition(offset: i + 3)).center);
    await tester.longPressAt(at);
    await spin(tester, 600);
    expect(state.textEditingValue.selection.textInside(full), 'возлюбил');
    await tapText(tester, 'Жирный');
    expect(blk()['marks'], [full.replaceFirst('возлюбил', '**возлюбил**')]);
    expect(blk()['text'], full);
    await tapText(tester, 'Маркер');
    // тот же порядок меток, что на iPhone
    expect(blk()['marks'], [full.replaceFirst('возлюбил', '**==возлюбил**==')]);
    await tapText(tester, 'Маркер');
    await tapText(tester, 'Готово');
    await spin(tester, 400);
    expect(ed, findsNothing);
    expect(sermonEditing.value, isNull);
    final shown = tester.widget<RichText>(find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == full).first);
    var bold = '';
    shown.text.visitChildren((s) {
      if (s is TextSpan && s.style?.fontWeight == FontWeight.w700 && s.text != null) bold += s.text!;
      return true;
    });
    expect(bold, 'возлюбил');
    // снять оформление — поле marks убирается
    await tester.tap(find.byWidgetPredicate((w) => w is RichText && w.text.toPlainText() == full).first);
    await spin(tester, 500);
    final st2 = tester.state<EditableTextState>(ed);
    (st2.widget.controller as RichController).selection = TextSelection(baseOffset: i, extentOffset: i + 8);
    await spin(tester, 200);
    await tapText(tester, 'Жирный');
    expect(blk()['marks'], isNull);
    final bytes = await tester.runAsync(() => sermonPdf(store.byId(id)!));
    expect(String.fromCharCodes(bytes!.take(5)), '%PDF-');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await spin(tester, 200);
  });
}

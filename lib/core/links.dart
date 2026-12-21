// Ссылки и ярлыки значка (Android): aobible.app/перевод/книга/глава[/стих] — открыть место (и перевод, если он
// установлен); kolos://read/John.3.16 — то же; kolos://continue, listen, search, plan — ярлыки при долгом нажатии.
// Нативная часть — канал kolos/link в KolosActivity.kt.
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/hub.dart';
import 'books.dart';
import 'modules.dart';
import 'panes.dart';

const _channel = MethodChannel('kolos/link');

Future<void> startLinks(WidgetRef ref) async {
  _channel.setMethodCallHandler((call) async {
    if (call.method == 'open' && call.arguments is String) openLink(ref, call.arguments as String);
  });
  try {
    final first = await _channel.invokeMethod<String>('initial');
    if (first != null) openLink(ref, first);
  } catch (_) {} // нет нативной части (Windows и др.)
}

void openLink(WidgetRef ref, String link) {
  final u = Uri.tryParse(link);
  if (u == null) return;
  if (u.scheme == 'kolos') {
    switch (u.host) {
      case 'read':
        final p = u.pathSegments.isEmpty ? '' : u.pathSegments.first;
        final a = p.split('.');
        final c = a.length > 1 ? int.tryParse(a[1]) : null;
        if (c != null) _go(ref, null, a[0], c, a.length > 2 ? int.tryParse(a[2]) ?? 1 : 1);
      case 'listen':
        Hub.openTab?.call(ref, 'bible');
        final ctx = Hub.navigatorKey.currentContext;
        if (ctx != null && Hub.listenFrom != null) Hub.listenFrom!(ctx, ref, 0, ref.read(panesProvider).first.ref);
      case 'search':
        Hub.openTab?.call(ref, 'search');
      case 'plan':
        Hub.openTab?.call(ref, 'plans');
      default:
        Hub.openTab?.call(ref, 'bible'); // «Продолжить чтение»: то место, где остановились
    }
    return;
  }
  // https://aobible.app/rst-plus/john/3/16
  final s = u.pathSegments.where((x) => x.isNotEmpty).toList();
  if (s.length < 3) return;
  final c = int.tryParse(s[2]);
  if (c == null) return;
  _go(ref, Uri.decodeComponent(s[0]), s[1], c, s.length > 3 ? int.tryParse(s[3]) ?? 1 : 1);
}

void _go(WidgetRef ref, String? moduleId, String rawBook, int chapter, int verse) {
  final low = rawBook.toLowerCase();
  final book = Books.instance.all.where((b) => b.id.toLowerCase() == low).firstOrNull?.id;
  if (book == null) return;
  Hub.openTab?.call(ref, 'bible');
  final panes = ref.read(panesProvider.notifier);
  if (moduleId != null && ModuleStore.instance.get(moduleId) != null) panes.setModule(0, moduleId);
  panes.navigate(0, VerseRef(book, chapter, verse));
}

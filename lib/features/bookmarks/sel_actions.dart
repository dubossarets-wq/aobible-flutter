// «Кнопки выделения»: какие действия стоят на карточке под выделенным стихом (sel_inline.dart) и в каком порядке.
// Настройка selActions — список имён; остальные действия есть в меню «⋯» верхней панели выделения.
// Те же имена — в Swift (swift/Kolos/Core/SelActions.swift).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/i18n.dart';
import '../../core/settings.dart';
import '../../ui/kit.dart';
import '../../ui/ios_style.dart';

const selActionIds = [
  'listen', 'sermon', 'part', 'interlinear', 'favorite', 'bookmark', 'note', 'copy', 'share', 'collect', //
  'guide', 'manuscripts', 'variants', 'commentary', 'xrefs', 'compare', 'image',
];

/// Как было до настройки
const selActionsDefault = ['listen', 'sermon', 'part', 'interlinear'];

/// Больше пяти ячеек с подписями в карточку на телефоне не помещается
const selActionsMax = 5;

/// Значок и подпись (ключ перевода)
(IconData, String) selActionLook(String id) => switch (id) {
      'listen' => (LucideIcons.headphones, 'Слушать'),
      'sermon' => (LucideIcons.scrollText, 'В проповедь'),
      'part' => (LucideIcons.scanText, 'Часть стиха'),
      'interlinear' => (LucideIcons.letterText, 'Подстрочник'),
      'favorite' => (LucideIcons.heart, 'В любимые'),
      'bookmark' => (LucideIcons.bookmark, 'Закладка'),
      'note' => (LucideIcons.notebookPen, 'Заметка'),
      'copy' => (LucideIcons.copy, 'Копировать'),
      'share' => (LucideIcons.share2, 'Поделиться'),
      'collect' => (LucideIcons.folderPlus, 'В подборку…'),
      'guide' => (LucideIcons.compass, 'Всё о стихе'),
      'manuscripts' => (LucideIcons.bookImage, 'Рукописи'),
      'variants' => (LucideIcons.gitCompare, 'Разночтения'),
      'commentary' => (LucideIcons.messageSquareText, 'Комментарии'),
      'xrefs' => (LucideIcons.link2, 'Параллельные места'),
      'compare' => (LucideIcons.bookCopy, 'Сравнить переводы'),
      _ => (LucideIcons.image, 'Картинка со стихом'),
    };

/// Выбранные действия по порядку (без повторов и неизвестных имён)
List<String> selActionsOf(Settings s) {
  final v = s.j['selActions'];
  if (v is! List) return selActionsDefault;
  final out = <String>[];
  for (final x in v) {
    if (x is String && selActionIds.contains(x) && !out.contains(x)) out.add(x);
  }
  return out.take(selActionsMax).toList();
}

/// Страница настройки: «На карточке» — перетаскивание за ручку справа, «−» убирает; ниже — остальные, «+» добавляет
class SelActionsEditor extends ConsumerWidget {
  const SelActionsEditor({super.key, required this.pal});
  final Palette pal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final ids = selActionsOf(s);
    final rest = [for (final id in selActionIds) if (!ids.contains(id)) id];
    final full = ids.length >= selActionsMax;
    void save(List<String> l) => ref.read(settingsProvider.notifier).set({'selActions': l});

    Widget header(String text) => Padding(
          padding: const EdgeInsets.only(top: 18, bottom: 6),
          child: Text(text, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: pal.muted)),
        );

    Widget row(String id, {required bool on, int? index}) {
      final (icon, title) = selActionLook(id);
      return Container(
        key: ValueKey(id),
        height: 52,
        decoration: BoxDecoration(color: pal.bg, border: Border(bottom: BorderSide(color: pal.line))),
        child: Row(children: [
          IconButton(
            tooltip: on ? t('Убрать с панели') : t('Добавить на панель'),
            onPressed: on ? () => save([...ids]..remove(id)) : full ? null : () => save([...ids, id]),
            icon: Icon(on ? Icons.remove_circle_rounded : Icons.add_circle_rounded, size: 24, color: on ? const Color(0xFFE5484D) : full ? pal.line : const Color(0xFF30A46C)),
          ),
          AIcon(ico(icon), size: 19, color: pal.text),
          const SizedBox(width: 12),
          Expanded(child: Text(t(title), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 15.5, color: pal.text))),
          if (index != null)
            ReorderableDragStartListener(
              index: index,
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14), child: Icon(Icons.drag_handle_rounded, size: 22, color: pal.muted)),
            ),
        ]),
      );
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text(t('Перетащите, чтобы изменить порядок. На панели — до пяти кнопок. «Часть стиха», «Всё о стихе» и некоторые другие видны, только когда выделен один стих.'),
          style: TextStyle(fontSize: 14.7, height: 1.5, color: pal.muted)),
      header(t('На панели')),
      if (ids.isEmpty) Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(t('Все действия — в меню «⋯»'), style: TextStyle(fontSize: 15, color: pal.muted))),
      ReorderableListView(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        buildDefaultDragHandles: false,
        onReorder: (from, to) {
          final l = [...ids];
          if (to > from) to--;
          l.insert(to, l.removeAt(from));
          save(l);
        },
        children: [for (var i = 0; i < ids.length; i++) row(ids[i], on: true, index: i)],
      ),
      header(t('В меню «⋯»')),
      for (final id in rest) row(id, on: false),
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(onPressed: () => save([...selActionsDefault]), child: Text(t('Как было'), style: TextStyle(fontSize: 15, color: pal.accent))),
      ),
    ]);
  }
}

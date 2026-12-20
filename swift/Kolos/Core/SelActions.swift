import Foundation

/// Действия над выделенными стихами. Какие стоят на панели и в каком порядке — выбирает человек
/// («Ещё» → «Кнопки выделения» или «⋯» → «Настроить кнопки…»); остальные — в меню «⋯» в порядке этого списка.
/// Та же настройка и те же имена — во Flutter (lib/features/bookmarks/sel_actions.dart).
enum SelAction: String, CaseIterable, Identifiable {
    case listen, sermon, part, interlinear, favorite, highlight, bookmark, note, copy, share, collect, guide,
         manuscripts, variants, commentary, xrefs, compare, image, parallel

    var id: String { rawValue }

    /// Подпись (ключ перевода)
    var title: String {
        switch self {
        case .listen: "Слушать"
        case .sermon: "В проповедь"
        case .part: "Часть стиха"
        case .interlinear: "Подстрочник"
        case .favorite: "В любимые"
        case .highlight: "Выделить цветом"
        case .bookmark: "Закладка"
        case .note: "Заметка"
        case .copy: "Копировать"
        case .share: "Поделиться"
        case .collect: "В подборку…"
        case .guide: "Всё о стихе"
        case .manuscripts: "Рукописи"
        case .variants: "Разночтения"
        case .commentary: "Толкования"
        case .xrefs: "Параллельные места"
        case .compare: "Сравнить переводы"
        case .image: "Картинка со стихом"
        case .parallel: "Перевод рядом"
        }
    }

    /// Значок SF Symbols
    var icon: String {
        switch self {
        case .listen: "headphones"
        case .sermon: "scroll"
        case .part: "selection.pin.in.out"
        case .interlinear: "text.alignleft"
        case .favorite: "heart"
        case .highlight: "highlighter"
        case .bookmark: "bookmark"
        case .note: "note.text"
        case .copy: "doc.on.doc"
        case .share: "square.and.arrow.up"
        case .collect: "folder.badge.plus"
        case .guide: "list.bullet.rectangle"
        case .manuscripts: "scroll"
        case .variants: "arrow.left.arrow.right"
        case .commentary: "text.book.closed"
        case .xrefs: "arrow.triangle.branch"
        case .compare: "rectangle.on.rectangle"
        case .image: "photo"
        case .parallel: "rectangle.split.2x1"
        }
    }

    /// Как было до настройки
    static let defaults: [SelAction] = [.listen, .sermon, .part, .interlinear, .favorite]
    /// Больше пяти кнопок с подписями в капсулу на телефоне не помещается
    static let maxOnBar = 5
    /// Ключ настройки: имена через запятую; «-» — на панели ничего (всё в «⋯»); пусто — как было
    static let storageKey = "selActions"

    static func parse(_ raw: String) -> [SelAction] {
        if raw.isEmpty { return defaults }
        if raw == "-" { return [] }
        var seen = Set<SelAction>()
        return raw.split(separator: ",").compactMap { SelAction(rawValue: String($0)) }.filter { seen.insert($0).inserted }.prefix(maxOnBar).map { $0 }
    }

    static func join(_ list: [SelAction]) -> String {
        list.isEmpty ? "-" : list.map(\.rawValue).joined(separator: ",")
    }
}

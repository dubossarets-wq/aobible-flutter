import SwiftUI

/// «Закладки и заметки»: Закладки · Любимые стихи · Заметки · Выделения · Подборки · История (у каждой число).
/// Удаление — смахиванием влево, сразу, с «Отменить» внизу
struct BookmarksView: View {
    @EnvironmentObject private var store: ModuleStore
    @EnvironmentObject private var marks: MarksStore
    @EnvironmentObject private var panes: PanesStore
    @Environment(\.openVerse) private var openVerse

    private enum Tab: String, CaseIterable, Identifiable {
        case bookmarks = "Закладки"
        case favorites = "Любимые стихи"
        case notes = "Заметки"
        case highlights = "Выделения"
        case collections = "Подборки"
        case history = "История"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .bookmarks: "bookmark"
            case .favorites: "heart"
            case .notes: "note.text"
            case .highlights: "highlighter"
            case .collections: "folder"
            case .history: "clock"
            }
        }
    }

    @State private var tab = Tab.bookmarks
    @State private var noteQuery = ""
    /// Окно выбора раздела
    @State private var showTabs = false
    /// «Слова» в заметках: язык слова («all» — все языки) и окно выбора языка
    @State private var wordLang = "all"
    @State private var showLangs = false
    /// Окна слова и статьи — те же, что в тексте Библии и в подстрочнике
    @StateObject private var req = StudyRequests()
    /// Заметки: 0 — к стихам, 1 — к словам (из подстрочника)
    @State private var noteSection = 0
    @State private var colorFilter = "all"
    @State private var openCollection: String?
    @State private var undo: (text: String, run: () -> Void)?

    // MARK: - Данные

    private var module: InstalledModule? {
        store.module(panes.primaryModule) ?? store.bibles.first
    }

    private func parts(_ key: String) -> (String, Int, Int)? {
        let p = key.split(separator: ".")
        guard p.count == 3, let c = Int(p[1]), let v = Int(p[2]) else { return nil }
        return (String(p[0]), c, v)
    }

    private func bibleOrder(_ a: String, _ b: String) -> Bool {
        guard let x = parts(a), let y = parts(b) else { return a < b }
        let oa = Books.all.firstIndex { $0.id == x.0 } ?? 999
        let ob = Books.all.firstIndex { $0.id == y.0 } ?? 999
        if oa != ob { return oa < ob }
        if x.1 != y.1 { return x.1 < y.1 }
        return x.2 < y.2
    }

    private func name(_ book: String, _ chapter: Int, _ verse: Int) -> String {
        let n = module?.books.first { $0.id == book }?.name ?? Books.info(book)?.name ?? book
        return "\(n) \(chapter):\(verse)"
    }

    private func count(_ t: Tab) -> Int {
        switch t {
        case .bookmarks: return marks.data.bookmarks.count
        case .favorites: return marks.data.favorites.count
        case .notes: return marks.data.notes.count + marks.data.wordNotes.count
        case .highlights: return marks.data.highlights.count
        case .collections: return marks.data.collections.count
        case .history: return panes.log.items.count
        }
    }

    private static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "dd.MM HH:mm"
        return f
    }()

    private func date(_ ms: Double?) -> String {
        guard let ms, ms > 0 else { return "" }
        return Self.dateFormat.string(from: Date(timeIntervalSince1970: ms / 1000))
    }

    private func fold(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "ё", with: "е")
    }

    // MARK: - Вид

    /// Открыт внутри чужой навигации («Ещё»): без своей NavigationStack
    var embedded = false

    var body: some View {
        if embedded { content } else { NavigationStack { content } }
    }

    private var content: some View {
        Group {
            VStack(spacing: 0) {
                tabs
                // в «Заметках» — переключатель «Стихи / Слова», у слов ещё и выбор языка
                if tab == .notes {
                    CapsuleSwitcher(options: [(0, countTitle("Стихи", marks.data.notes.count)),
                                              (1, countTitle("Слова", marks.data.wordNotes.count))], selection: $noteSection)
                        .padding(.horizontal, Chrome.barInset)
                        .padding(.bottom, 4)
                    if noteSection == 1 && !marks.data.wordNotes.isEmpty {
                        langRow
                    }
                }
                if tab == .history {
                    // вся история чтения — по дням, со временем и переводом, выбор «Всё / День / Месяц» (как «Ещё» → «История»)
                    HistoryList(log: panes.log, embedded: true)
                } else {
                    List {
                        switch tab {
                        case .bookmarks: bookmarksList
                        case .favorites: favoritesList
                        case .notes: notesList
                        case .highlights: highlightsList
                        case .collections: collectionsList
                        case .history: EmptyView()
                        }
                    }
                    .listStyle(.insetGrouped)
                    .bottomSearch($noteQuery, prompt: "Поиск по заметкам", isOn: tab == .notes && sortedNotes.count > 3)
                }
            }
            // фон как у списка — строка выбора раздела выглядит так же, как строки настроек, и в светлой теме
            .background(Color(.systemGroupedBackground))
            .background(StudySheets(req: req) { b, c, v in openVerse(b, c, v) })
            .navigationTitle("Закладки и заметки")
            .navigationBarTitleDisplayMode(.inline)
            .overlay(alignment: .bottom) {
                if let u = undo {
                    HStack(spacing: 14) {
                        Text(u.text).font(.subheadline).bidi(u.text)
                        Button("Отменить") {
                            u.run()
                            undo = nil
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .padding(.horizontal, 18).padding(.vertical, 12)
                    .glassEffect(.regular, in: Capsule())
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.default, value: undo?.text)
        }
    }

    /// «Стихи 3» — число через пробел, без точки; ноль не пишется
    private func countTitle(_ key: String.LocalizationValue, _ n: Int) -> String {
        n > 0 ? String(localized: key) + "  \(n)" : String(localized: key)
    }

    /// Пункт окна выбора: значок, название, число записей; выбранный — на плашке цвета акцента
    private struct Choice: Identifiable {
        let id: String
        let icon: String?
        let title: LocalizedStringKey
        let count: Int
    }

    /// Строка выбора как «Язык» в настройках: название слева, выбранное значение серым справа и ⇅;
    /// нажатие — своё окно со списком (выбранный пункт на плашке, а не галочкой; число справа; всё в одну строку)
    private func pickerRow(_ title: LocalizedStringKey, icon: String?, value: LocalizedStringKey, count: Int,
                           shown: Binding<Bool>, choices: [Choice], selected: String, pick: @escaping (String) -> Void) -> some View {
        Button { shown.wrappedValue = true } label: {
            HStack(spacing: 6) {
                Text(title).foregroundStyle(.primary)
                Spacer(minLength: 8)
                if let icon { Image(systemName: icon).font(.subheadline) }
                Text(value)
                Text("\(count)").foregroundStyle(.tertiary)
                Image(systemName: "chevron.up.chevron.down").font(.footnote.weight(.semibold))
            }
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .padding(.horizontal, 20)
            .frame(minHeight: 50)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 25, style: .continuous))
            .padding(.horizontal, Chrome.barInset)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title) + Text(": ") + Text(value))
        .popover(isPresented: shown, arrowEdge: .top) {
            VStack(spacing: 2) {
                ForEach(choices) { c in
                    let on = c.id == selected
                    Button {
                        pick(c.id)
                        shown.wrappedValue = false
                    } label: {
                        HStack(spacing: 12) {
                            if let icon = c.icon {
                                Image(systemName: icon)
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                                    .frame(width: 24)
                            }
                            Text(c.title)
                                .fontWeight(on ? .semibold : .regular)
                                .foregroundStyle(on ? Color.accentColor : Color.primary)
                                // название целиком в одну строку: окно само становится шире
                                .fixedSize()
                            Spacer(minLength: 16)
                            Text("\(c.count)")
                                .monospacedDigit()
                                .foregroundStyle(on ? Color.accentColor : Color.secondary)
                        }
                        .lineLimit(1)
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                        .background {
                            if on { Capsule().fill(Color.accentColor.opacity(0.16)) }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
            .frame(minWidth: 250)
            .presentationCompactAdaptation(.popover)
        }
    }

    /// Выбор раздела: «Раздел … Заметки 3 ⇅» (как «Язык» в настройках)
    private var tabs: some View {
        pickerRow("Раздел", icon: tab.icon, value: LocalizedStringKey(tab.rawValue), count: count(tab), shown: $showTabs,
                  choices: Tab.allCases.map { Choice(id: $0.rawValue, icon: $0.icon, title: LocalizedStringKey($0.rawValue), count: count($0)) },
                  selected: tab.rawValue) { id in
            if let t = Tab(rawValue: id) { tab = t }
        }
        .sensoryFeedback(.selection, trigger: tab)
    }

    /// Язык слова — по его буквам: иврит, греческий, латынь (у Вульгаты), остальное — «Другие»
    private static func wordLanguage(_ w: String) -> String {
        for u in w.unicodeScalars {
            switch u.value {
            case 0x0590...0x05FF, 0xFB1D...0xFB4F: return "he"
            case 0x0370...0x03FF, 0x1F00...0x1FFF: return "el"
            case 0x0400...0x04FF: return "ru"
            case 0x0041...0x005A, 0x0061...0x007A, 0x00C0...0x024F: return "la"
            default: continue
            }
        }
        return "other"
    }

    private static let wordLangs: [(id: String, title: LocalizedStringKey)] = [
        ("he", "Иврит"), ("el", "Греческий"), ("la", "Латынь"), ("ru", "Русский"), ("other", "Другие"),
    ]

    /// Выбор языка слов: «Все языки» и языки, слова на которых есть в заметках
    private var langRow: some View {
        let notes = marks.data.wordNotes
        var counts: [String: Int] = [:]
        for n in notes { counts[Self.wordLanguage(n.word), default: 0] += 1 }
        let present = Self.wordLangs.filter { counts[$0.id] != nil }
        let choices = [Choice(id: "all", icon: nil, title: "Все языки", count: notes.count)]
            + present.map { Choice(id: $0.id, icon: nil, title: $0.title, count: counts[$0.id] ?? 0) }
        let cur = choices.first { $0.id == wordLang } ?? choices[0]
        return pickerRow("Язык", icon: nil, value: cur.title, count: cur.count, shown: $showLangs, choices: choices, selected: cur.id) { id in
            wordLang = id
        }
        .sensoryFeedback(.selection, trigger: wordLang)
    }

    private func empty(_ icon: String, _ title: LocalizedStringKey, _ hint: LocalizedStringKey) -> some View {
        Section {
            ContentUnavailableView {
                Label(title, systemImage: icon)
            } description: {
                Text(hint)
            }
        }
    }

    private func row(title: String, icon: String? = nil, tint: Color = .accentColor, meta: String = "", sub: String? = nil, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    if let icon { Image(systemName: icon).font(.footnote).foregroundStyle(tint) }
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.tint).lineLimit(1)
                    if !meta.isEmpty { Text(meta).font(.caption).foregroundStyle(.secondary) }
                }
                if let sub, !sub.isEmpty {
                    Text(sub).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func offer(_ text: String, _ run: @escaping () -> Void) {
        undo = (text, run)
        let t = text
        Task {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if undo?.text == t { undo = nil }
        }
    }

    // MARK: - Закладки

    @ViewBuilder private var bookmarksList: some View {
        if let first = panes.panes.first, let p = panes.livePlace(first.id) {
            Section {
                Button {
                    openVerse(p.book, p.chapter, max(p.verse, 1))
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "play.fill").foregroundStyle(.white)
                            .frame(width: 40, height: 40).background(Color.accentColor, in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Продолжить чтение").font(.caption).foregroundStyle(.secondary)
                            Text(name(p.book, p.chapter, max(p.verse, 1))).font(.headline).foregroundStyle(.primary)
                            if let m = module, let t = store.verseText(module: m.id, book: p.book, chapter: p.chapter, verse: max(p.verse, 1)) {
                                Text(t).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                    }
                }
                .buttonStyle(.plain)
            }
        }
        if marks.data.bookmarks.isEmpty {
            empty("bookmark", "Закладок пока нет", "Зажмите стих и нажмите «Закладка».")
        } else {
            Section {
                ForEach(marks.data.bookmarks, id: \.at) { b in
                    row(title: name(b.book, b.chapter, b.verse), icon: "bookmark.fill", meta: date(b.at), sub: b.text) {
                        openVerse(b.book, b.chapter, b.verse)
                    }
                    .swipeActions {
                        Button("Удалить", role: .destructive) {
                            let i = marks.data.bookmarks.firstIndex { $0.at == b.at } ?? 0
                            marks.removeBookmark(b)
                            offer(String(localized: "Закладка удалена")) { marks.restoreBookmark(b, at: i) }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Любимые

    @ViewBuilder private var favoritesList: some View {
        if marks.data.favorites.isEmpty {
            empty("heart", "Любимых стихов пока нет", "Дважды нажмите на стих — он станет любимым.")
        } else {
            Section {
                ForEach(marks.data.favorites, id: \.at) { f in
                    row(title: name(f.book, f.chapter, f.verse), icon: "heart.fill", tint: Color(hex: 0xd9475e), sub: f.text) {
                        openVerse(f.book, f.chapter, f.verse)
                    }
                    .swipeActions {
                        Button("Убрать", role: .destructive) {
                            let i = marks.data.favorites.firstIndex { $0.at == f.at } ?? 0
                            marks.removeFavorite(f.id)
                            offer(String(localized: "Убрано из любимых стихов")) { marks.restoreFavorite(f, at: i) }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Заметки

    private struct NoteRow: Identifiable {
        let key: String
        let entry: NoteEntry
        var id: String { key }
    }

    private var sortedNotes: [NoteRow] {
        marks.data.notes.compactMap { k, e -> NoteRow? in
            parts(k) == nil ? nil : NoteRow(key: k, entry: e)
        }.sorted { ($0.entry.updated ?? $0.entry.at ?? 0) > ($1.entry.updated ?? $1.entry.at ?? 0) }
    }

    @ViewBuilder private var notesList: some View {
        // два раздела: заметки к стихам (и частям стиха) и заметки к отдельным словам; переключатель — над списком
        if noteSection == 1 { wordNotesList } else { verseNotesList }
    }

    /// Слово в заметках: сверху слово оригинала (цветом) и русское значение рядом; ниже — место, номер Стронга
    /// маленькой плашкой (у Вульгаты — «Вульгата») и дата справа. Нажатие — страница слова в словаре
    private func wordNoteRow(_ n: WordNote) -> some View {
        Button { openWord(n) } label: {
            VStack(alignment: .leading, spacing: 5) {
                // отдельные подписи в строке слева направо: еврейское слово не переворачивает строку
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(n.word)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                    if !n.gloss.isEmpty {
                        Text(n.gloss)
                            .font(.body)
                            .foregroundStyle(.primary)
                    }
                }
                .lineLimit(1)
                HStack(spacing: 8) {
                    Text(name(n.book, n.chapter, n.verse))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    let tag = n.src == "vulg" ? String(localized: "Вульгата") : n.strongs
                    if !tag.isEmpty {
                        Text(tag)
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(.tertiarySystemFill), in: Capsule())
                    }
                    Spacer(minLength: 6)
                    Text(date(n.at))
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
                .lineLimit(1)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Страница слова в словаре — тот же запрос, что при нажатии на слово в подстрочнике
    private func openWord(_ n: WordNote) {
        let st = n.strongs.split(separator: " ").map(String.init)
        // у Септуагинты и Вульгаты ищется слово оригинала, у остальных — слово перевода
        let text = (n.src == "lxx" || n.src == "vulg" || n.gloss.isEmpty) ? n.word : n.gloss
        var ow: OrigInfo?
        if let f = st.first, n.src != "vulg" { ow = OrigInfo(orig: n.word, morph: nil, num: Align.strongNum(f)) }
        req.openedAt = Date()
        req.open(.word(WordRequest(text: text, strongs: st, morph: [], book: n.book, chapter: n.chapter, verse: n.verse, origWord: ow)))
    }

    @ViewBuilder private var wordNotesList: some View {
        let all = marks.data.wordNotes
        if all.isEmpty {
            empty("textformat.abc", "Слов в заметках пока нет", "Зажмите слово в подстрочнике и выберите «В заметки».")
        } else {
            let q = fold(noteQuery.trimmingCharacters(in: .whitespaces))
            // слов выбранного языка не осталось (удалили) — показываются все, как и в строке выбора
            let mine = all.filter { Self.wordLanguage($0.word) == wordLang }
            let byLang = wordLang == "all" || mine.isEmpty ? all : mine
            let list = q.isEmpty ? byLang : byLang.filter { fold($0.word + " " + $0.gloss + " " + $0.strongs + " " + name($0.book, $0.chapter, $0.verse)).contains(q) }
            Section {
                ForEach(list) { n in
                    HStack(spacing: 12) {
                        wordNoteRow(n)
                        // в Библию — к этому месту, в том же переводе, где выделили слово
                        Button {
                            panes.useModule(n.mod, store)
                            openVerse(n.book, n.chapter, n.verse)
                        } label: {
                            Image(systemName: "book")
                                .font(.system(size: 16, weight: .medium))
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 38, height: 38)
                                .background(Color.accentColor.opacity(0.13), in: Circle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("Открыть в Библии")
                    }
                    .swipeActions {
                        Button("Удалить", role: .destructive) {
                            if let (e, i) = marks.removeWordNote(n.id) {
                                offer(String(localized: "Слово удалено")) { marks.restoreWordNote(e, at: i) }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var verseNotesList: some View {
        let all = sortedNotes
        if all.isEmpty {
            empty("note.text", "Заметок пока нет", "Зажмите стих и нажмите «Заметка».")
        } else {
            let q = fold(noteQuery.trimmingCharacters(in: .whitespaces))
            let list = q.isEmpty ? all : all.filter { n in
                guard let (b, c, v) = parts(n.key) else { return false }
                return fold(n.entry.text + " " + (n.entry.label ?? "") + " " + name(b, c, v)).contains(q)
            }
            Section {
                ForEach(list) { n in
                    if let (b, c, v) = parts(n.key) {
                        row(title: n.entry.label?.isEmpty == false ? n.entry.label! : name(b, c, v), icon: "note.text",
                            meta: date(n.entry.updated ?? n.entry.at), sub: n.entry.text) {
                            openVerse(b, c, v)
                        }
                        .swipeActions {
                            Button("Удалить", role: .destructive) {
                                if let e = marks.removeNote(n.key) {
                                    offer(String(localized: "Заметка удалена")) { marks.restoreNote(n.key, e) }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Выделения

    @ViewBuilder private var highlightsList: some View {
        if marks.data.highlights.isEmpty {
            empty("highlighter", "Выделений пока нет", "Зажмите стих и нажмите маркер.")
        } else {
            let used = hlColors.filter { c in marks.data.highlights.values.contains(c.id) }
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip("Все", count: marks.data.highlights.count, color: nil, on: colorFilter == "all") { colorFilter = "all" }
                        ForEach(used) { c in
                            chip(marks.colorName(c), count: marks.data.highlights.values.filter { $0 == c.id }.count, color: c.color, on: colorFilter == c.id) {
                                colorFilter = c.id
                            }
                        }
                    }
                }
                // лента до краёв карточки, отступ — у содержимого (иначе плашки обрезались в 12 пт от края)
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .softEdges()
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
            }
            let keys = marks.data.highlights.filter { colorFilter == "all" || $0.value == colorFilter }.map { $0.key }.sorted(by: bibleOrder)
            Section {
                ForEach(keys.indices, id: \.self) { i in
                    let k = keys[i]
                    if let (b, c, v) = parts(k) {
                        let col = hlColor(marks.data.highlights[k])
                        Button {
                            openVerse(b, c, v)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Circle().fill(col?.color ?? .secondary).frame(width: 12, height: 12)
                                    Text(name(b, c, v)).font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                                }
                                if i < 200, let m = module, let t = store.verseText(module: m.id, book: b, chapter: c, verse: v) {
                                    Text(t).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .swipeActions {
                            Button("Убрать", role: .destructive) {
                                let old = marks.data.highlights[k]
                                marks.setHighlight(keys: [k], color: nil)
                                offer(String(localized: "Выделение убрано")) { marks.setHighlight(keys: [k], color: old) }
                            }
                        }
                    }
                }
            }
        }
    }

    private func chip(_ title: String, count: Int, color: Color?, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let color { Circle().fill(color).frame(width: 10, height: 10) }
                Text(LocalizedStringKey(title))
                Text("\(count)").foregroundStyle(on ? .white.opacity(0.8) : .secondary)
            }
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(on ? Color.accentColor : Color.secondary.opacity(0.14), in: Capsule())
            .foregroundStyle(on ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Подборки

    @ViewBuilder private var collectionsList: some View {
        if let id = openCollection, let c = marks.data.collections.first(where: { $0.id == id }) {
            Section {
                Button {
                    openCollection = nil
                } label: {
                    Label("Все подборки", systemImage: "chevron.left").font(.subheadline)
                }
            }
            Section("\(c.name) · \(c.items.count)") {
                ForEach(c.items.sorted { bibleOrder($0.id, $1.id) }, id: \.id) { it in
                    row(title: name(it.book, it.chapter, it.verse), sub: it.text) {
                        openVerse(it.book, it.chapter, it.verse)
                    }
                    .swipeActions {
                        Button("Убрать", role: .destructive) {
                            let i = c.items.firstIndex { $0.id == it.id } ?? 0
                            marks.removeFromCollection(c.id, item: it.id)
                            offer(String(localized: "Убрано из подборки")) { marks.restoreCollectionItem(c.id, it, at: i) }
                        }
                    }
                }
            }
        } else if marks.data.collections.isEmpty {
            empty("folder", "Подборок пока нет", "Зажмите стих → «⋯» → «В подборку…».")
        } else {
            Section {
                ForEach(marks.data.collections) { c in
                    Button {
                        openCollection = c.id
                    } label: {
                        HStack {
                            Label(c.name, systemImage: "folder").foregroundStyle(.primary)
                            Spacer()
                            Text("\(c.items.count) ст.").font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                    .swipeActions {
                        Button("Удалить", role: .destructive) {
                            let i = marks.data.collections.firstIndex { $0.id == c.id } ?? 0
                            marks.removeCollection(c.id)
                            offer(String(localized: "Подборка «\(c.name)» удалена")) { marks.restoreCollection(c, at: i) }
                        }
                    }
                }
            }
        }
    }

}

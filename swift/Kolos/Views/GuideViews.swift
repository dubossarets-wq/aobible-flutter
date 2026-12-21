import SwiftUI

// «Путеводитель» и «Симфония» — как в веб-версии (TopicsSheet.jsx, SymphonySheet.jsx). Нажатие на ссылку или текст
// стиха открывает место в читалке.

/// Ссылки пункта: кнопками в строку; с текстами стихов — каждая отдельной строкой с текстом
private struct GuideRefs: View {
    @EnvironmentObject private var store: ModuleStore
    @Environment(\.openVerse) private var openVerse
    let refs: [String]
    var texts = false
    var moduleId: String?

    var body: some View {
        let list = refs.compactMap { OsisRef($0) }
        if texts, let m = moduleId {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(list.enumerated()), id: \.offset) { _, r in
                    VStack(alignment: .leading, spacing: 3) {
                        chip(r)
                        let t = store.refText(module: m, r)
                        if !t.isEmpty {
                            Text(verbatim: t).font(.subheadline).foregroundStyle(.primary)
                                .contentShape(Rectangle())
                                .onTapGesture { openVerse(r.book, r.chapter, r.verse) }
                        }
                    }
                }
            }
        } else {
            FlowLayout(spacing: 6) {
                ForEach(Array(list.enumerated()), id: \.offset) { _, r in chip(r) }
            }
        }
    }

    private func chip(_ r: OsisRef) -> some View {
        Button { openVerse(r.book, r.chapter, r.verse) } label: {
            Text(verbatim: GuideData.label(r))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct CountRow: View {
    let title: String
    let count: Int?

    var body: some View {
        HStack {
            Text(verbatim: title)
            Spacer()
            if let count { Text(verbatim: "\(count)").font(.subheadline).foregroundStyle(.secondary).monospacedDigit() }
        }
    }
}

// MARK: - Путеводитель

struct GuideView: View {
    @EnvironmentObject private var panes: PanesStore
    @State private var index: GuideIndex?
    @State private var failed = false
    @AppStorage("guideTab") private var tab = "sections"
    @State private var query = ""
    /// Все темы: название и написание для поиска; по алфавиту
    @State private var names: [(id: String, name: String, key: String)] = []

    var body: some View {
        Group {
            if let index {
                list(index)
            } else if failed {
                ContentUnavailableView("Не удалось загрузить путеводитель. Проверьте связь.", systemImage: "wifi.slash")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Путеводитель")
        .navigationBarTitleDisplayMode(.inline)
        .bottomSearch($query, prompt: "Найти тему", isOn: index != nil)
        .offlinePack(.guide, size: "≈ 22 МБ")
        .task { await load() }
    }

    private func load() async {
        guard index == nil else { return }
        do {
            let ix = try await GuideData.index()
            names = ix.topics.keys.map { ($0, ix.name($0), GuideData.fold(ix.name($0))) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            index = ix
        } catch {
            failed = true
        }
    }

    private func topicRow(_ ix: GuideIndex, _ id: String) -> some View {
        NavigationLink { GuideTopicView(id: id, title: ix.name(id)) } label: { CountRow(title: ix.name(id), count: ix.topics[id]?.n) }
    }

    @ViewBuilder private func list(_ ix: GuideIndex) -> some View {
        let q = GuideData.fold(query.trimmingCharacters(in: .whitespaces))
        List {
            if q.isEmpty {
                Section {
                    Picker("Показать", selection: $tab) {
                        Text("Разделы").tag("sections")
                        Text("По книгам").tag("books")
                        Text("По алфавиту").tag("abc")
                    }
                    .pickerStyle(.menu)
                }
                switch tab {
                case "books":
                    ForEach([("OT", "Ветхий Завет"), ("NT", "Новый Завет")], id: \.0) { t, title in
                        Section(LocalizedStringKey(title)) {
                            ForEach(ix.books.keys.filter { Books.info($0)?.t == t }.sorted { (GuideData.bookOrder[$0] ?? 999) < (GuideData.bookOrder[$1] ?? 999) }, id: \.self) { b in
                                NavigationLink { GuideBookView(book: b, chapter: nil, index: ix) } label: { CountRow(title: Books.info(b)?.name ?? b, count: ix.books[b]) }
                            }
                        }
                    }
                case "abc":
                    Section { ForEach(names, id: \.id) { topicRow(ix, $0.id) } }
                default:
                    ForEach(ix.sections, id: \.id) { s in
                        Section(GuideData.said(s.ru, s.en)) {
                            ForEach(s.topics.filter { ix.topics[$0] != nil }, id: \.self) { topicRow(ix, $0) }
                        }
                    }
                }
            } else {
                let found = names.filter { $0.key.hasPrefix(q) } + names.filter { !$0.key.hasPrefix(q) && $0.key.contains(q) }
                if found.isEmpty {
                    ContentUnavailableView("Нет такой темы", systemImage: "magnifyingglass")
                } else {
                    Section { ForEach(found.prefix(400), id: \.id) { topicRow(ix, $0.id) } }
                }
            }
        }
    }
}

/// Тема: пункты со ссылками — по смыслу или в порядке книг; выбор завета и книги, тексты стихов
struct GuideTopicView: View {
    @EnvironmentObject private var panes: PanesStore
    let id: String
    let title: String
    @State private var topic: GuideTopic?
    @State private var failed = false
    @AppStorage("guideOrder") private var order = "sense"
    @AppStorage("guideTexts") private var texts = false
    @State private var part = "all"
    @State private var book = ""

    private struct Row: Identifiable {
        let id: Int
        let group: String?
        let title: String
        let r: [String]
        let f: [String]
    }

    var body: some View {
        Group {
            if let topic {
                content(topic)
            } else if failed {
                ContentUnavailableView("Не удалось загрузить путеводитель. Проверьте связь.", systemImage: "wifi.slash")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(Text(verbatim: title))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard topic == nil else { return }
            do { topic = try await GuideData.topic(id) } catch { failed = true }
        }
    }

    private func inPart(_ b: String) -> Bool { part == "all" || Books.info(b)?.t == part }
    private func ok(_ r: String) -> Bool {
        guard let b = OsisRef(r)?.book else { return false }
        return book.isEmpty ? inPart(b) : b == book
    }

    @ViewBuilder private func content(_ t: GuideTopic) -> some View {
        let counts = countsOf(t)
        let books = counts.keys.sorted { (GuideData.bookOrder[$0] ?? 999) < (GuideData.bookOrder[$1] ?? 999) }
        let moduleId = panes.panes.first?.moduleId
        List {
            Section {
                Picker("Порядок", selection: $order) {
                    Text("По смыслу").tag("sense")
                    Text("По книгам").tag("books")
                }
                .pickerStyle(.segmented)
                Picker("Где искать", selection: $part) {
                    Text("Вся Библия").tag("all")
                    Text("Ветхий Завет").tag("OT")
                    Text("Новый Завет").tag("NT")
                }
                .pickerStyle(.segmented)
                .onChange(of: part) { _, _ in book = "" }
                if books.count > 1 {
                    Picker("Книга", selection: $book) {
                        Text("Все книги (\(counts.values.reduce(0, +)))").tag("")
                        ForEach(books, id: \.self) { b in Text(verbatim: "\(Books.info(b)?.name ?? b) (\(counts[b] ?? 0))").tag(b) }
                    }
                }
                Toggle("Тексты стихов", isOn: $texts)
            }
            if order == "books" { byBooks(t, moduleId) } else { bySense(t, moduleId) }
        }
    }

    /// Книги темы и число мест в них (без повторов)
    private func countsOf(_ t: GuideTopic) -> [String: Int] {
        var seen = Set<String>()
        var counts: [String: Int] = [:]
        for p in t.parts {
            for x in p.items {
                for r in x.r + (x.f ?? []) {
                    guard seen.insert(r).inserted, let b = OsisRef(r)?.book, inPart(b) else { continue }
                    counts[b, default: 0] += 1
                }
            }
        }
        return counts
    }

    @ViewBuilder private func bySense(_ t: GuideTopic, _ moduleId: String?) -> some View {
        ForEach(Array(t.parts.enumerated()), id: \.offset) { _, p in
            let rows = rowsOf(p)
            if !rows.isEmpty {
                Section {
                    ForEach(rows) { x in
                        VStack(alignment: .leading, spacing: 6) {
                            if let g = x.group { Text(verbatim: g).font(.footnote.weight(.semibold)).foregroundStyle(.secondary) }
                            if !x.title.isEmpty { Text(verbatim: x.title) }
                            if !x.r.isEmpty { GuideRefs(refs: x.r, texts: texts, moduleId: moduleId) }
                            if !x.f.isEmpty {
                                Text("Исполнение").font(.footnote).foregroundStyle(.secondary)
                                GuideRefs(refs: x.f, texts: texts, moduleId: moduleId)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    if p.ru != nil { Text(verbatim: GuideData.said(p.ru, p.en)) }
                }
            }
        }
    }

    private func rowsOf(_ p: GuidePart) -> [Row] {
        var out: [Row] = []
        var group: String?
        for (i, x) in p.items.enumerated() {
            let r = x.r.filter(ok), f = (x.f ?? []).filter(ok)
            if r.isEmpty && f.isEmpty { continue }
            let g = x.g.flatMap { $0.isEmpty ? nil : GuideData.said($0.first, $0.count > 1 ? $0[1] : nil) }
            out.append(Row(id: i, group: g != group ? g : nil, title: GuideData.said(x.ru, x.en), r: r, f: f))
            group = g
        }
        return out
    }

    /// Все ссылки темы в порядке книг; у каждой — подписи пунктов
    @ViewBuilder private func byBooks(_ t: GuideTopic, _ moduleId: String?) -> some View {
        let groups = Self.byBook(t, ok)
        ForEach(groups, id: \.book) { g in
            Section {
                ForEach(g.rows, id: \.r) { x in
                    VStack(alignment: .leading, spacing: 4) {
                        GuideRefs(refs: [x.r], texts: texts, moduleId: moduleId)
                        if !x.names.isEmpty { Text(verbatim: x.names.joined(separator: ", ")).font(.subheadline).foregroundStyle(.secondary) }
                    }
                }
            } header: {
                Text(verbatim: "\(Books.info(g.book)?.name ?? g.book)  \(g.rows.count)")
            }
        }
    }

    private static func byBook(_ t: GuideTopic, _ ok: (String) -> Bool) -> [(book: String, rows: [(r: String, names: [String])])] {
        var all: [String: (ref: OsisRef, names: [String])] = [:]
        for p in t.parts {
            for x in p.items {
                let name = GuideData.said(x.ru, x.en)
                for r in x.r + (x.f ?? []) where ok(r) {
                    guard let ref = OsisRef(r) else { continue }
                    var e = all[r] ?? (ref, [])
                    if !name.isEmpty && !e.names.contains(name) { e.names.append(name) }
                    all[r] = e
                }
            }
        }
        let sorted = all.sorted { a, b in
            let oa = GuideData.bookOrder[a.value.ref.book] ?? 999, ob = GuideData.bookOrder[b.value.ref.book] ?? 999
            if oa != ob { return oa < ob }
            if a.value.ref.chapter != b.value.ref.chapter { return a.value.ref.chapter < b.value.ref.chapter }
            return a.value.ref.verse < b.value.ref.verse
        }
        var out: [(book: String, rows: [(r: String, names: [String])])] = []
        for (r, v) in sorted {
            if out.last?.book != v.ref.book { out.append((v.ref.book, [])) }
            out[out.count - 1].rows.append((r, v.names))
        }
        return out
    }
}

/// Книга: главы по порядку, в каждой — темы, пункты и места этой главы
struct GuideBookView: View {
    let book: String
    let chapter: Int?
    let index: GuideIndex
    @State private var data: [String: [GuideBookItem]]?
    @State private var failed = false

    var body: some View {
        Group {
            if let data {
                content(data)
            } else if failed {
                ContentUnavailableView("Не удалось загрузить путеводитель. Проверьте связь.", systemImage: "wifi.slash")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(Text(verbatim: Books.info(book)?.name ?? book))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            guard data == nil else { return }
            do { data = try await GuideData.book(book) } catch { failed = true }
        }
    }

    private func content(_ d: [String: [GuideBookItem]]) -> some View {
        let chapters = d.keys.compactMap(Int.init).sorted()
        return ScrollViewReader { proxy in
            List {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(chapters, id: \.self) { c in
                                Button { withAnimation { proxy.scrollTo("ch-\(c)", anchor: .top) } } label: {
                                    Text(verbatim: "\(c)").font(.subheadline.weight(.semibold)).frame(minWidth: 34, minHeight: 32)
                                        .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                }
                ForEach(chapters, id: \.self) { c in
                    Section {
                        Text("Глава \(c)").font(.headline).id("ch-\(c)")
                        ForEach(topics(d[String(c)] ?? []), id: \.id) { g in
                            VStack(alignment: .leading, spacing: 6) {
                                NavigationLink { GuideTopicView(id: g.id, title: index.name(g.id)) } label: {
                                    Text(verbatim: index.name(g.id)).font(.subheadline.weight(.semibold))
                                }
                                ForEach(Array(g.items.enumerated()), id: \.offset) { _, x in
                                    GuideRefs(refs: [x.r])
                                    let s = GuideData.said(x.ru, x.en)
                                    if !s.isEmpty { Text(verbatim: s).font(.subheadline).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                }
            }
            .task {
                if let chapter { try? await Task.sleep(for: .milliseconds(150)); proxy.scrollTo("ch-\(chapter)", anchor: .top) }
            }
        }
    }

    private func topics(_ items: [GuideBookItem]) -> [(id: String, items: [GuideBookItem])] {
        var out: [(id: String, items: [GuideBookItem])] = []
        var at: [String: Int] = [:]
        for x in items where index.topics[x.t] != nil {
            if let i = at[x.t] { out[i].items.append(x) } else { at[x.t] = out.count; out.append((x.t, [x])) }
        }
        return out
    }
}

// MARK: - Симфония

struct SymphonyView: View {
    @State private var words: [SymWord]?
    @State private var failed = false
    @AppStorage("symLetter") private var letter = "А"
    @State private var query = ""
    @State private var byLetter: [String: [SymWord]] = [:]
    @State private var letters: [String] = []
    @State private var folded: [String] = []
    @State private var limit = 300

    var body: some View {
        Group {
            if let words {
                list(words)
            } else if failed {
                ContentUnavailableView("Не удалось загрузить Симфонию. Проверьте связь.", systemImage: "wifi.slash")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Симфония")
        .navigationBarTitleDisplayMode(.inline)
        .bottomSearch($query, prompt: "Найти слово", isOn: words != nil)
        .offlinePack(.symphony, size: "≈ 5 МБ")
        .onChange(of: query) { _, _ in limit = 300 }
        .task { await load() }
    }

    private func load() async {
        guard words == nil else { return }
        do {
            let w = try await GuideData.symWords()
            var m: [String: [SymWord]] = [:]
            var order: [String] = []
            for x in w {
                let l = GuideData.letterOf(x.word)
                if m[l] == nil { order.append(l) }
                m[l, default: []].append(x)
            }
            byLetter = m
            letters = order
            folded = w.map { GuideData.fold($0.word) }
            if m[letter] == nil { letter = order.first ?? "А" }
            words = w
        } catch {
            failed = true
        }
    }

    private func row(_ w: SymWord) -> some View {
        NavigationLink { SymphonyWordView(word: w.word) } label: { CountRow(title: w.word, count: w.n) }
    }

    /// Слова буквы — группами по первым двум буквам («На», «Не», «Ни»…)
    private func groups(_ list: [SymWord]) -> [(key: String, words: [SymWord])] {
        var out: [(key: String, words: [SymWord])] = []
        for w in list {
            let s = String(GuideData.fold(w.word).prefix(2))
            let key = s.prefix(1).uppercased() + s.dropFirst()
            if out.last?.key != key { out.append((key, [])) }
            out[out.count - 1].words.append(w)
        }
        return out
    }

    /// Сверху — лента букв и под ней лента слогов (обе листаются вбок и всегда на виду), ниже — слова буквы по слогам
    @ViewBuilder private func list(_ all: [SymWord]) -> some View {
        let q = GuideData.fold(query.trimmingCharacters(in: .whitespaces))
        let gs = groups(byLetter[letter] ?? [])
        ScrollViewReader { proxy in
            List {
                if q.isEmpty {
                    ForEach(gs, id: \.key) { g in
                        Section {
                            ForEach(g.words, id: \.word) { row($0) }
                        } header: {
                            // переход к слогу — к заголовку, чтобы «Др 111» был виден над словами
                            HStack(spacing: 6) {
                                Text(verbatim: g.key)
                                Text(verbatim: "\(g.words.count)").foregroundStyle(.tertiary).monospacedDigit()
                            }
                            .id("g:" + g.key)
                        }
                    }
                } else {
                    let found = Self.search(q, all, folded)
                    if found.isEmpty {
                        ContentUnavailableView("Нет такого слова", systemImage: "magnifyingglass")
                    } else {
                        Section {
                            ForEach(found.prefix(limit), id: \.word) { row($0) }
                            if found.count > limit {
                                Button("Показать ещё (\(found.count - limit))") { limit += 600 }
                            }
                        }
                    }
                }
            }
            .listSectionSpacing(.compact)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaBar(edge: .top, spacing: 0) {
                if q.isEmpty { strips(gs, proxy) }
            }
        }
    }

    private func strips(_ gs: [(key: String, words: [SymWord])], _ proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 8) {
            ScrollViewReader { bar in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(letters, id: \.self) { l in
                            Button {
                                letter = l
                                if let g = groups(byLetter[l] ?? []).first { proxy.scrollTo("g:" + g.key, anchor: .top) }
                            } label: {
                                Text(verbatim: l).font(.headline)
                                    .frame(width: 40, height: 40)
                                    .foregroundStyle(l == letter ? Color.white : Color.primary)
                                    .background(l == letter ? Color.accentColor : Color.secondary.opacity(0.12),
                                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .id(l)
                        }
                    }
                    .padding(.horizontal, Chrome.barInset)
                }
                .onAppear { bar.scrollTo(letter, anchor: .center) }
            }
            if gs.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(gs, id: \.key) { g in
                            Button { withAnimation { proxy.scrollTo("g:" + g.key, anchor: .top) } } label: {
                                Text(verbatim: g.key).font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 12).frame(height: 32)
                                    .foregroundStyle(Color.accentColor)
                                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, Chrome.barInset)
                }
            }
        }
        .padding(.vertical, 6)
    }

    /// Сначала слова с этого начала, потом — где оно внутри
    private static func search(_ q: String, _ all: [SymWord], _ folded: [String]) -> [SymWord] {
        var head: [SymWord] = [], mid: [SymWord] = []
        for (i, w) in folded.enumerated() {
            if w.hasPrefix(q) { head.append(all[i]) } else if w.contains(q) { mid.append(all[i]) }
        }
        return head + mid
    }
}

/// Слово симфонии: все стихи с ним по книгам, соседние формы того же слова, выбор завета и книги
struct SymphonyWordView: View {
    @EnvironmentObject private var store: ModuleStore
    @Environment(\.openVerse) private var openVerse
    @State var word: String
    @State private var letter: [String: SymEntry]?
    @State private var index: SymIndex?
    @State private var failed = false
    @AppStorage("symPart") private var part = "all"
    @State private var book = ""
    @State private var shown = 40

    private var moduleId: String? {
        store.module("rst-plus") != nil ? "rst-plus" : nil
    }

    var body: some View {
        Group {
            if moduleId == nil {
                ContentUnavailableView("Нужен Синодальный перевод (RST+): добавьте его в библиотеке модулей.", systemImage: "books.vertical")
            } else if let letter, let index {
                content(letter, index)
            } else if failed {
                ContentUnavailableView("Не удалось загрузить Симфонию. Проверьте связь.", systemImage: "wifi.slash")
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(Text(verbatim: word))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: GuideData.letterOf(word)) {
            do {
                index = try await GuideData.symIndex()
                letter = try await GuideData.symLetter(GuideData.letterOf(word))
            } catch {
                failed = true
            }
        }
        .onChange(of: word) { _, _ in book = ""; shown = 40 }
        .onChange(of: part) { _, _ in book = ""; shown = 40 }
        .onChange(of: book) { _, _ in shown = 40 }
    }

    @ViewBuilder private func content(_ letter: [String: SymEntry], _ index: SymIndex) -> some View {
        if let e = letter[word] {
            let forms = Set(e.f.map { $0.lowercased() })
            // формы того же слова: общий номер начальной формы
            let family = e.l.isEmpty ? [word] : letter.keys.filter { k in letter[k]?.l.contains(where: { e.l.contains($0) }) ?? false }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            let inPart = index.refs(e).filter { part == "all" || Books.info($0.book)?.t == part }
            let counts = Dictionary(grouping: inPart, by: \.book).mapValues(\.count)
            let books = counts.keys.sorted { (GuideData.bookOrder[$0] ?? 999) < (GuideData.bookOrder[$1] ?? 999) }
            let list = book.isEmpty ? inPart : inPart.filter { $0.book == book }
            List {
                if family.count > 1 {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(family, id: \.self) { n in
                                    Button { word = n } label: {
                                        Text(verbatim: n).font(.subheadline.weight(.medium)).padding(.horizontal, 10).padding(.vertical, 5)
                                            .foregroundStyle(n == word ? Color.white : Color.primary)
                                            .background(n == word ? Color.accentColor : Color.secondary.opacity(0.12), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                Section {
                    Picker("Где искать", selection: $part) {
                        Text("Вся Библия").tag("all")
                        Text("Ветхий Завет").tag("OT")
                        Text("Новый Завет").tag("NT")
                    }
                    .pickerStyle(.segmented)
                    if books.count > 1 {
                        Picker("Книга", selection: $book) {
                            Text("Все книги (\(inPart.count))").tag("")
                            ForEach(books, id: \.self) { b in Text(verbatim: "\(Books.info(b)?.name ?? b) (\(counts[b] ?? 0))").tag(b) }
                        }
                    }
                }
                let visible = Array(list.prefix(shown))
                ForEach(groupByBook(visible), id: \.book) { g in
                    Section {
                        ForEach(Array(g.refs.enumerated()), id: \.offset) { _, r in verse(r, forms) }
                    } header: {
                        Text(verbatim: "\(Books.info(g.book)?.name ?? g.book)  \(counts[g.book] ?? g.refs.count)")
                    }
                }
                if list.count > shown {
                    Button("Показать ещё (\(list.count - shown))") { shown += 80 }
                }
                Section {
                } footer: {
                    Text("Синодальный перевод (RST+)")
                }
            }
        } else {
            ContentUnavailableView("Нет такого слова", systemImage: "magnifyingglass")
        }
    }

    private func groupByBook(_ refs: [OsisRef]) -> [(book: String, refs: [OsisRef])] {
        var out: [(book: String, refs: [OsisRef])] = []
        for r in refs {
            if out.last?.book != r.book { out.append((r.book, [])) }
            out[out.count - 1].refs.append(r)
        }
        return out
    }

    private func verse(_ r: OsisRef, _ forms: Set<String>) -> some View {
        let text = moduleId.flatMap { store.verseText(module: $0, book: r.book, chapter: r.chapter, verse: r.verse) } ?? ""
        return VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: GuideData.label(r)).font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor)
            Text(Self.marked(text, forms)).font(.subheadline)
        }
        .contentShape(Rectangle())
        .onTapGesture { openVerse(r.book, r.chapter, r.verse) }
    }

    private static let wordRe = try? NSRegularExpression(pattern: "[\\p{L}\\p{M}]+(?:-[\\p{L}\\p{M}]+)*")

    /// Текст стиха, формы слова — подсвечены
    static func marked(_ text: String, _ forms: Set<String>) -> AttributedString {
        guard let re = wordRe else { return AttributedString(text) }
        let ns = text as NSString
        var out = AttributedString()
        var at = 0
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let w = ns.substring(with: m.range)
            guard forms.contains(w.lowercased()) else { continue }
            if m.range.location > at { out += AttributedString(ns.substring(with: NSRange(location: at, length: m.range.location - at))) }
            var hit = AttributedString(w)
            hit.swiftUI.backgroundColor = Color.yellow.opacity(0.35)
            hit.swiftUI.font = .subheadline.weight(.semibold)
            out += hit
            at = m.range.location + m.range.length
        }
        if at < ns.length { out += AttributedString(ns.substring(from: at)) }
        return out
    }
}

// MARK: - Без сети

/// Кнопка «⋯» вверху: скачать раздел целиком на телефон (или удалить скачанное); идёт загрузка — кольцо с долей
private struct OfflinePack: ViewModifier {
    let pack: GuideData.Pack
    let size: String
    @State private var done = false
    @State private var progress: Double?
    @State private var failed = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if let progress {
                        ProgressView(value: progress).progressViewStyle(.circular).accessibilityLabel("Скачивается")
                    } else {
                        Menu {
                            if done {
                                Label("Скачано — работает без сети", systemImage: "checkmark.icloud")
                                Button("Удалить с телефона", systemImage: "trash", role: .destructive) {
                                    GuideData.removeDownload(pack)
                                    done = false
                                }
                            } else {
                                Button {
                                    Task { await run() }
                                } label: {
                                    Label("Скачать для работы без сети (\(size))", systemImage: "arrow.down.circle")
                                }
                            }
                        } label: {
                            Image(systemName: done ? "checkmark.icloud" : "ellipsis")
                        }
                        .accessibilityLabel("Без сети")
                    }
                }
            }
            .onAppear { done = GuideData.isDownloaded(pack) }
            .alert("Не удалось скачать. Проверьте связь.", isPresented: $failed) { Button("OK", role: .cancel) {} }
    }

    private func run() async {
        progress = 0
        do {
            try await GuideData.download(pack) { progress = $0 }
            done = true
        } catch {
            failed = true
        }
        progress = nil
    }
}

extension View {
    func offlinePack(_ p: GuideData.Pack, size: String) -> some View { modifier(OfflinePack(pack: p, size: size)) }
}

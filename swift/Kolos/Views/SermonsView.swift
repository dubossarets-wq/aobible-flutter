import SwiftUI

/// Проповеди: список; нажатие открывает редактор
struct SermonsView: View {
    @EnvironmentObject private var sermons: SermonStore
    @State private var query = ""
    @State private var openId: String?

    private var list: [Sermon] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let all = sermons.sermons
        guard !q.isEmpty else { return all }
        return all.filter { $0.title.lowercased().contains(q) || ($0.series ?? "").lowercased().contains(q) || ($0.subtitle ?? "").lowercased().contains(q) }
    }

    var body: some View {
        List {
            if sermons.sermons.isEmpty {
                ContentUnavailableView {
                    Label("Нет проповедей", systemImage: "scroll")
                } description: {
                    Text("Нажмите «+» или выделите стих в чтении и выберите «В проповедь».")
                }
            }
            ForEach(list) { s in
                NavigationLink {
                    SermonEditor(id: s.id)
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.title.isEmpty ? "Без названия" : s.title).font(.headline)
                        HStack(spacing: 8) {
                            if let d = SermonStore.dayText(s.date) { Text(d) }
                            if let sr = s.series, !sr.isEmpty { Text("· \(sr)") }
                            Text("· блоков: \(s.blocks.count)")
                        }
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    }
                }
                .swipeActions {
                    Button("Удалить", role: .destructive) { sermons.remove(s.id) }
                }
            }
        }
        .navigationTitle("Проповеди")
        .navigationBarTitleDisplayMode(.large)
        .bottomSearch($query, prompt: "Название или тема")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    openId = sermons.create("Новая проповедь").id
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Новая проповедь")
            }
        }
        .navigationDestination(item: $openId) { SermonEditor(id: $0) }
    }
}

/// Редактор: заголовок, дата, блоки по порядку (стих, свой текст, заметка для себя); «Кафедра»; «Поделиться»
struct SermonEditor: View {
    @EnvironmentObject private var sermons: SermonStore
    @EnvironmentObject private var panes: PanesStore
    @EnvironmentObject private var store: ModuleStore
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var showAddVerse = false
    @State private var showTopics = false
    /// «Отменить / Повторить»: снимки проповеди (до 50 шагов); правки текста, идущие подряд, — один шаг
    @State private var undo: [Sermon] = []
    @State private var redo: [Sermon] = []
    @State private var lastEdit = Date.distantPast
    /// растёт при отмене и возврате — поля текста перечитывают содержимое
    @State private var version = 0
    @State private var askDelete = false
    /// Масштаб текста в редакторе: 70–200 %, шаг 10 (ключ sermonZoom — как у Flutter-версии)
    @AppStorage("sermonZoom") private var zoom = 100
    @State private var copyId: String?
    /// после какого блока вставлять стих (nil — в конец)
    @State private var insertAfter: String?
    /// Стих добавляется над этим блоком (а не под ним)
    @State private var insertBefore: String?

    private var binding: Binding<Sermon>? {
        guard let s = sermons.get(id) else { return nil }
        return Binding(get: { sermons.get(id) ?? s }, set: { record(); sermons.upsert($0) })
    }

    private var typeSize: DynamicTypeSize {
        switch zoom {
        case ..<75: return .small
        case ..<90: return .medium
        case ..<110: return .large
        case ..<125: return .xLarge
        case ..<145: return .xxLarge
        case ..<175: return .xxxLarge
        default: return .accessibility1
        }
    }

    private func record() {
        guard let cur = sermons.get(id) else { return }
        let now = Date()
        if undo.isEmpty || now.timeIntervalSince(lastEdit) > 0.8 {
            undo.append(cur)
            if undo.count > 50 { undo.removeFirst() }
            redo.removeAll()
        }
        lastEdit = now
    }

    private func step(back: Bool) {
        guard let cur = sermons.get(id) else { return }
        if back {
            guard let p = undo.popLast() else { return }
            redo.append(cur)
            sermons.upsert(p)
        } else {
            guard let p = redo.popLast() else { return }
            undo.append(cur)
            sermons.upsert(p)
        }
        lastEdit = .distantPast
        version += 1
    }

    /// Куда сейчас тянут блок (подсвечивается кнопка «+» в этом промежутке)
    @State private var dropGap: String?

    private func gapKey(_ after: String?, _ before: String?) -> String { "\(after ?? "-")|\(before ?? "-")" }

    /// Переносит блок в промежуток: после блока after, перед блоком before; оба пусты — в конец
    private func moveBlock(_ bid: String, after: String?, before: String?) {
        guard let sb = binding else { return }
        var blocks = sb.wrappedValue.blocks
        guard let from = blocks.firstIndex(where: { $0.id == bid }) else { return }
        let blk = blocks.remove(at: from)
        var to = blocks.count
        if let a = after, let i = blocks.firstIndex(where: { $0.id == a }) {
            to = i + 1
        } else if let b = before, let i = blocks.firstIndex(where: { $0.id == b }) {
            to = i
        } else if after == nil, before != nil {
            to = 0
        }
        blocks.insert(blk, at: to)
        guard blocks.map(\.id) != sb.wrappedValue.blocks.map(\.id) else { return }
        record()
        withAnimation(.snappy(duration: 0.25)) { sb.wrappedValue.blocks = blocks }
    }

    private func add(_ b: SermonBlock, after: String?, before: String? = nil) {
        record()
        sermons.insert([b], into: id, after: after, before: before)
    }

    /// Меню кнопки «+»: какой блок вставить в это место
    @ViewBuilder
    private func addMenu(after: String?, before: String? = nil) -> some View {
        Button { insertAfter = after; insertBefore = before; showAddVerse = true } label: { Label("Стих", systemImage: BlockIcon.verse) }
        Button { add(SermonBlock(type: "text", text: ""), after: after, before: before) } label: { Label("Свой текст", systemImage: BlockIcon.text) }
        Button { add(SermonBlock(type: "note", text: ""), after: after, before: before) } label: { Label("Заметка для себя", systemImage: BlockIcon.note) }
    }

    /// Кнопка «+» между блоками: линия, значок, линия. Нажатие — меню «Стих / Свой текст / Заметка для себя»
    private func inserter(after: String?, before: String? = nil) -> some View {
        Menu {
            addMenu(after: after, before: before)
        } label: {
            let hot = dropGap == gapKey(after, before)
            // только значок; когда сюда тянут блок — стрелка и тонкая линия цвета акцента
            Image(systemName: hot ? "arrow.down.circle.fill" : "plus.circle.fill")
                .font(.system(size: 22))
                .foregroundStyle(.tint)
                .frame(maxWidth: .infinity, minHeight: 30)
                .background(alignment: .center) {
                    if hot { Capsule().fill(Color.accentColor).frame(height: 2) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Добавить блок")
        // сюда можно перетащить блок (зажать и перенести)
        .dropDestination(for: String.self) { items, _ in
            guard let b = items.first else { return false }
            moveBlock(b, after: after, before: before)
            return true
        } isTargeted: { dropGap = $0 ? gapKey(after, before) : (dropGap == gapKey(after, before) ? nil : dropGap) }
    }

    var body: some View {
        if let sb = binding {
            let s = sb.wrappedValue
            List {
                Section {
                    TextField("Название", text: sb.title)
                        .font(.headline)
                    TextField("Подзаголовок", text: Binding(get: { s.subtitle ?? "" }, set: { sb.wrappedValue.subtitle = $0 }))
                    Button { showTopics = true } label: {
                        HStack {
                            Text("Тема").foregroundStyle(.primary)
                            Spacer()
                            let t = (s.series ?? "").trimmingCharacters(in: .whitespaces)
                            Text(t.isEmpty ? String(localized: "Не выбрана") : t)
                                .foregroundStyle(t.isEmpty ? Color.secondary : Color.accentColor)
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(.tertiary)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    DatePicker("Дата", selection: Binding(
                        get: { PlanLogic.day0(s.date ?? PlanLogic.localDate()) },
                        set: { sb.wrappedValue.date = PlanLogic.localDate($0) }
                    ), displayedComponents: .date)
                }
                Section("Блоки") {
                    // кнопка «+» над первым блоком, между блоками и в конце — новый блок встаёт ровно в это место
                    // полосы над и под каждым блоком — на всю ширину блока (от значка до правого края текста)
                    inserter(after: nil, before: s.blocks.first?.id)
                        .modifier(FullSeparator())
                    ForEach(s.blocks) { b in
                        BlockRow(block: b) { updated in
                            if let i = sb.wrappedValue.blocks.firstIndex(where: { $0.id == b.id }) {
                                sb.wrappedValue.blocks[i] = updated
                            }
                        }
                        .id("\(b.id)-\(version)")
                        .modifier(FullSeparator())
                        // зажать — и перетащить на другой блок или на «+» между блоками (без всплывающих меню)
                        .modifier(BlockDrag(id: b.id) { dragged in
                            // на сам блок: тянули вниз — встаёт под ним, вверх — над ним
                            let ids = s.blocks.map(\.id)
                            let from = ids.firstIndex(of: dragged) ?? 0
                            let to = ids.firstIndex(of: b.id) ?? 0
                            if from < to { moveBlock(dragged, after: b.id, before: nil) } else { moveBlock(dragged, after: nil, before: b.id) }
                        })
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                withAnimation { sb.wrappedValue.blocks.removeAll { $0.id == b.id } }
                            } label: { Label("Удалить", systemImage: "trash") }
                        }
                        if b.id != s.blocks.last?.id {
                            inserter(after: b.id)
                                .modifier(FullSeparator())
                        }
                    }
                    // в конце — такая же кнопка «+», как между блоками
                    if let last = s.blocks.last {
                        inserter(after: last.id)
                            .modifier(FullSeparator())
                    }
                }
                Section {
                    Button { if let n = sermons.duplicate(id) { copyId = n } } label: { Label("Сделать копию", systemImage: "doc.on.doc") }
                    Button(role: .destructive) { askDelete = true } label: {
                        Label { Text("Удалить проповедь") } icon: { Image(systemName: "trash") }
                    }
                    // и значок красный, не только надпись
                    .foregroundStyle(.red)
                    .confirmationDialog("Удалить проповедь?", isPresented: $askDelete, titleVisibility: .visible) {
                        Button("Удалить проповедь", role: .destructive) {
                            sermons.remove(id)
                            dismiss()
                        }
                        Button("Отмена", role: .cancel) {}
                    }
                }
            }
            .dynamicTypeSize(typeSize)
            .environment(\.defaultMinListRowHeight, 30)
            .scrollDismissesKeyboard(.interactively)
            .onTapGesture {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
            .navigationTitle(s.title.isEmpty ? "Проповедь" : s.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    NavigationLink {
                        PulpitView(id: id)
                    } label: {
                        Image(systemName: "text.viewfinder")
                    }
                    .accessibilityLabel("Кафедра")
                    ShareLink(item: SermonStore.text(s), preview: SharePreview(s.title.isEmpty ? "Проповедь" : s.title)) { Image(systemName: "square.and.arrow.up") }
                    Menu {
                        Button { step(back: true) } label: { Label("Отменить", systemImage: "arrow.uturn.backward") }
                            .disabled(undo.isEmpty)
                        Button { step(back: false) } label: { Label("Повторить", systemImage: "arrow.uturn.forward") }
                            .disabled(redo.isEmpty)
                        Divider()
                        // размер подбирают несколькими нажатиями — меню после них не закрывается
                        Button { zoom = max(70, zoom - 10) } label: { Label("Уменьшить", systemImage: "textformat.size.smaller") }
                            .disabled(zoom <= 70)
                            .menuActionDismissBehavior(.disabled)
                        Button { zoom = 100 } label: { Label("\(zoom) %", systemImage: "textformat.size") }
                            .menuActionDismissBehavior(.disabled)
                        Button { zoom = min(200, zoom + 10) } label: { Label("Увеличить", systemImage: "textformat.size.larger") }
                            .disabled(zoom >= 200)
                            .menuActionDismissBehavior(.disabled)
                        Divider()
                        ShareLink(item: SermonPDFFile(sermon: s), preview: SharePreview(s.title.isEmpty ? "PDF" : s.title)) {
                            Label("Печать и PDF", systemImage: "printer")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $showAddVerse) {
                AddVerseSheet { items, moduleId in
                    record()
                    let blocks = SermonStore.versesToBlocks(items, moduleId: moduleId)
                    sermons.insert(blocks, into: id, after: insertAfter, before: insertBefore)
                }
            }
            .sheet(isPresented: $showTopics) {
                TopicPickerSheet(current: s.series ?? "", custom: sermons.sermons.compactMap { $0.series?.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty && !SermonTopics.presets.contains($0) }) { picked in
                    record()
                    sb.wrappedValue.series = picked
                }
            }
            .navigationDestination(item: $copyId) { SermonEditor(id: $0) }
        } else {
            ContentUnavailableView("Проповедь удалена", systemImage: "scroll")
        }
    }
}

/// Выбор темы проповеди: свои темы, готовый список, поиск; новую тему можно создать здесь же
private struct TopicPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let current: String
    /// темы из других проповедей, которых нет в готовом списке
    let custom: [String]
    let onPick: (String) -> Void
    @State private var query = ""
    @State private var creating = false
    @State private var newName = ""

    private func fold(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "ё", with: "е") }

    private func matches(_ t: String) -> Bool {
        let q = fold(query.trimmingCharacters(in: .whitespaces))
        return q.isEmpty || fold(t).contains(q)
    }

    private func pick(_ t: String) {
        onPick(t.trimmingCharacters(in: .whitespaces))
        dismiss()
    }

    private func row(_ t: String, label: String? = nil) -> some View {
        Button { pick(t) } label: {
            HStack {
                Text(label ?? t).foregroundStyle(.primary)
                Spacer()
                if t == current { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let own = Array(Set(custom + (current.isEmpty || SermonTopics.presets.contains(current) ? [] : [current])))
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let ready = SermonTopics.presets.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let exists = (own + ready).contains { fold($0) == fold(q) }
        NavigationStack {
            List {
                Section {
                    Button { newName = q; creating = true } label: { Label("Новая тема…", systemImage: "plus.circle.fill") }
                    if !q.isEmpty && !exists {
                        Button { pick(q) } label: { Label("Создать тему «\(q)»", systemImage: "plus") }
                    }
                    row("", label: String(localized: "Без темы"))
                }
                let mine = own.filter(matches)
                if !mine.isEmpty {
                    Section("Мои темы") { ForEach(mine, id: \.self) { row($0) } }
                }
                let list = ready.filter(matches)
                if !list.isEmpty {
                    Section("Готовые темы") { ForEach(list, id: \.self) { row($0) } }
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Найти тему")
            .navigationTitle("Тема проповеди")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } } }
            .alert("Новая тема", isPresented: $creating) {
                TextField("Название темы", text: $newName)
                Button("Создать") {
                    if !newName.trimmingCharacters(in: .whitespaces).isEmpty { pick(newName) }
                }
                Button("Отмена", role: .cancel) {}
            } message: {
                Text("Одно-два слова: молитва, дары, исцеление…")
            }
        }
        .presentationDetents([.large])
    }
}

/// Блок можно зажать и перетащить: на другой блок или на кнопку «+» между блоками
private struct BlockDrag: ViewModifier {
    let id: String
    let onDrop: (String) -> Void

    func body(content: Content) -> some View {
        content
            .draggable(id)
            .dropDestination(for: String.self) { items, _ in
                guard let b = items.first, b != id else { return false }
                onDrop(b)
                return true
            }
    }
}

/// Полоса между строками списка — на всю ширину строки: от левого края (значок блока) до правого края текста,
/// а не от начала текста, как у системной
private struct FullSeparator: ViewModifier {
    func body(content: Content) -> some View {
        content
            .listRowSeparator(.visible)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
            .alignmentGuide(.listRowSeparatorTrailing) { d in d.width }
    }
}

/// Значки видов блока: стих — Библия, свой текст — строки, заметка для себя — карандаш (те же, что в меню «+»)
private enum BlockIcon {
    static let verse = "book"
    static let text = "text.alignleft"
    static let note = "pencil"

    static func of(_ type: String) -> String {
        switch type {
        case "verse": verse
        case "note": note
        default: text
        }
    }
}

private struct BlockRow: View {
    let block: SermonBlock
    let onChange: (SermonBlock) -> Void
    @State private var draft = ""
    @State private var loaded = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: BlockIcon.of(block.type))
                .font(.body)
                .foregroundStyle(block.type == "verse" ? Color.accentColor : (block.type == "note" ? Color.orange : Color.secondary))
                .frame(width: 22)
            content
        }
        // на всю ширину строки — полосы над и под блоком доходят до правого края
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var content: some View {
        switch block.type {
        case "verse":
            VStack(alignment: .leading, spacing: 6) {
                Text(SermonStore.ref(block, full: true)).font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                if let tx = SermonStore.verseTexts(block), tx.count > 1, let v = block.verse {
                    ForEach(tx.indices, id: \.self) { i in
                        Text("\(v + i) \(tx[i])")
                    }
                } else {
                    Text(block.text)
                }
                ForEach((block.alt ?? []).indices, id: \.self) { i in
                    let a = (block.alt ?? [])[i]
                    Text("\(a.n ?? ""): " + (a.t ?? []).map { a.il == true ? Markup.plain($0) : $0 }.joined(separator: " "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        default:
            VStack(alignment: .leading, spacing: 4) {
                if block.type == "note" {
                    Text("Заметка для себя (не уходит в «Поделиться»)")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
                TextField(block.type == "note" ? "Заметка" : "Свой текст: **жирный**, *курсив*", text: Binding(
                    get: { loaded ? draft : block.text },
                    set: {
                        loaded = true
                        draft = $0
                        var b = block
                        b.text = $0
                        onChange(b)
                    }
                ), axis: .vertical)
            }
        }
    }
}

/// Добавление стиха в проповедь по ссылке: «Ин 3:16», «Ин 3:16-18»; текст берётся из первого перевода
private struct AddVerseSheet: View {
    @EnvironmentObject private var store: ModuleStore
    @EnvironmentObject private var panes: PanesStore
    @Environment(\.dismiss) private var dismiss
    let onAdd: ([VerseItem], String) -> Void
    @State private var text = ""
    @State private var error = false

    private var module: InstalledModule? {
        store.module(panes.primaryModule) ?? store.bibles.first
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Ин 3:16 или Ин 3:16-18", text: $text)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit(add)
                } footer: {
                    if error { Text("Не нашёл такое место в переводе.").foregroundStyle(.red) }
                }
            }
            .navigationTitle("Стих в проповедь")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Добавить", action: add).disabled(text.isEmpty) }
            }
        }
        .presentationDetents([.medium])
        // Непрозрачный фон — внутри окна, а не presentationBackground: со своим presentationBackground система в iOS 26 не растягивает окно плавно из «парящего» вида на всю ширину (поднимается, а ширина прибавляется рывком)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    private func add() {
        guard let m = module, let r = RefParser.parse(text) else { error = true; return }
        let last = max(r.verse, r.endVerse ?? r.verse)
        var items: [VerseItem] = []
        for v in r.verse...min(last, r.verse + 60) {
            if let t = store.verseText(module: m.id, book: r.book, chapter: r.chapter, verse: v) {
                items.append(VerseItem(book: r.book, chapter: r.chapter, verse: v, text: t, moduleId: m.id))
            }
        }
        guard !items.isEmpty else { error = true; return }
        onAdd(items, m.id)
        dismiss()
    }
}

/// «Кафедра»: крупный текст для служения; экран не гаснет
struct PulpitView: View {
    @EnvironmentObject private var sermons: SermonStore
    let id: String
    @AppStorage("pulpitSize") private var size = 28.0

    var body: some View {
        if let s = sermons.get(id) {
            ScrollView {
                VStack(alignment: .leading, spacing: size * 0.8) {
                    Text(s.title).font(.system(size: size * 1.2, weight: .bold))
                    ForEach(s.blocks.filter { $0.type != "note" }) { b in
                        if b.isVerse {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(SermonStore.ref(b, full: true)).font(.system(size: size * 0.7, weight: .semibold)).foregroundStyle(.tint)
                                Text(b.text).font(.system(size: size))
                            }
                        } else {
                            Text(SermonStore.formatted(b.text)).font(.system(size: size))
                        }
                    }
                }
                .padding(20)
            }
            .navigationTitle("Кафедра")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .bottomBar) {
                    Slider(value: $size, in: 18...60, step: 2).frame(width: 200)
                }
            }
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        }
    }
}

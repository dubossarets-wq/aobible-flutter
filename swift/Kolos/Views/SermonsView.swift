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
                            if let sr = s.series, !sr.isEmpty { Text(verbatim: sr) }
                            Text("блоков: \(s.blocks.count)")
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
    /// у каких блоков отмена изменила текст — только их поля перечитываются (остальные карточки не пересоздаются,
    /// поэтому возвращённый блок появляется так же плавно, как исчезал)
    @State private var rev: [String: Int] = [:]
    /// Стих, который сейчас оформляют: под его блоком — панель (как меню стиха в тексте Библии)
    @State private var formatting: String?
    /// Блок, в котором сейчас поле ввода (правка текста или оформление стиха): его нельзя поднять долгим нажатием
    @State private var focusedBlock: String?
    @StateObject private var verseBar = FormatBarModel()

    /// Появление и уход панели под стихом — как у меню стиха в тексте Библии
    private var barTransition: AnyTransition { .opacity.combined(with: .scale(scale: 0.94, anchor: .top)) }
    @State private var askDelete = false
    /// Масштаб текста блоков: 70–200 % (ключ sermonZoom — как у Flutter-версии). Двумя пальцами — плавно, как в тексте
    /// Библии; в меню «⋯» — шагами по 10
    @AppStorage("sermonZoom") private var zoom = 100
    @State private var pinchBase: Int?
    @State private var copyId: String?
    /// после какого блока вставлять стих (nil — в конец)
    @State private var insertAfter: String?
    /// Стих добавляется над этим блоком (а не под ним)
    @State private var insertBefore: String?

    private var binding: Binding<Sermon>? {
        guard let s = sermons.get(id) else { return nil }
        return Binding(get: { sermons.get(id) ?? s }, set: { record(); sermons.upsert($0) })
    }

    /// Масштаб двумя пальцами: развести — крупнее, свести — мельче; текст меняется плавно (шаг 1 %), прокрутка не мешает
    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { g in
                if pinchBase == nil { pinchBase = zoom }
                let z = Int((Double(pinchBase ?? zoom) * g.magnification).rounded())
                let v = min(200, max(70, z))
                if v != zoom { zoom = v }
            }
            .onEnded { _ in pinchBase = nil }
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
        let target: Sermon
        if back {
            guard let p = undo.popLast() else { return }
            redo.append(cur)
            target = p
        } else {
            guard let p = redo.popLast() else { return }
            undo.append(cur)
            target = p
        }
        // блоки, чей текст изменился, перечитывают поле; появление и исчезновение блоков — плавно, как при удалении
        let old = Dictionary(cur.blocks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for b in target.blocks where old[b.id] != nil && old[b.id]?.text != b.text { rev[b.id, default: 0] += 1 }
        withAnimation(.snappy(duration: 0.25)) { sermons.upsert(target) }
        lastEdit = .distantPast
        version += 1
    }

    /// Куда сейчас тянут блок (подсвечивается кнопка «+» в этом промежутке)
    @State private var dropGap: String?

    // MARK: перенос блока пальцем — как в списках iOS: карточка идёт за пальцем, остальные расступаются

    /// Какой блок сейчас тянут; порядок блоков во время переноса (сохраняется один раз — когда отпустили)
    @State private var dragId: String?
    @State private var dragOrder: [String]?
    /// Где центр перетаскиваемой карточки (по пальцу) и на сколько палец ниже центра карточки, за которую взяли
    @State private var dragCenter: CGFloat = 0
    @State private var grabDelta: CGFloat?
    /// Места карточек в колонке (без сдвига перетаскиваемой)
    @State private var frames: [String: CGRect] = [:]
    @State private var swapTick = 0

    /// Где палец (в колонке блоков) и прокрутка у края, пока блок тянут
    @State private var fingerY: CGFloat = 0
    @State private var auto = DragAutoScroll()

    /// Зажали карточку: она приподнимается и висит под пальцем там, где её взяли
    private func liftBlock(_ id: String, fingerY y: CGFloat, blocks: [SermonBlock]) {
        guard dragId == nil, let f = frames[id] else { return }
        dragOrder = blocks.map(\.id)
        grabDelta = y - f.midY
        fingerY = y
        dragCenter = f.midY
        dragId = id
        // палец у края — список едет сам, карточка остаётся под пальцем
        auto.onScroll = { d in
            fingerY += d
            dragMoved(id, fingerY: fingerY)
        }
    }

    /// Палец сдвинулся: карточка идёт за ним; прошла середину соседней — они меняются местами
    private func dragMoved(_ id: String, fingerY y: CGFloat) {
        guard dragId == id, let g = grabDelta else { return }
        fingerY = y
        dragCenter = y - g
        guard var order = dragOrder, let i = order.firstIndex(of: id) else { return }
        if i + 1 < order.count, let next = frames[order[i + 1]], dragCenter > next.midY {
            order.swapAt(i, i + 1)
        } else if i > 0, let prev = frames[order[i - 1]], dragCenter < prev.midY {
            order.swapAt(i, i - 1)
        } else {
            return
        }
        withAnimation(.snappy(duration: 0.22)) { dragOrder = order }
        swapTick += 1
    }

    /// Отпустили: новый порядок сохраняется (одна запись для «Отменить»), карточка плавно встаёт в своё место
    private func dropBlock(_ sb: Binding<Sermon>) {
        auto.onScroll = nil
        guard let id = dragId else { return }
        if let order = dragOrder, order != sb.wrappedValue.blocks.map(\.id) {
            let byId = Dictionary(sb.wrappedValue.blocks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            sb.wrappedValue.blocks = order.compactMap { byId[$0] }
        }
        let home = frames[id]?.midY ?? dragCenter
        withAnimation(.snappy(duration: 0.22)) {
            dragCenter = home
        } completion: {
            dragId = nil
            dragOrder = nil
            grabDelta = nil
        }
    }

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

    /// Щель между карточками и размер кружка «+» с вырезом вокруг
    static let cardGap: CGFloat = 8
    static let plusRing: CGFloat = 40

    /// Карточка блока: зажать — и перетащить на другую карточку или на «+» (без всплывающих меню); крестик в углу — удалить
    private func card(_ b: SermonBlock, sb: Binding<Sermon>, all: [SermonBlock]) -> some View {
        cardFace(b, sb: sb)
            // место карточки в колонке: по нему видно, когда висящая карточка прошла середину соседней
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("blocks")) } action: { frames[b.id] = $0 }
            // зажать и вести — системный жест: пока палец не задержался, страница прокручивается как обычно
            .gesture(LiftGesture(
                auto: auto,
                enabled: focusedBlock != b.id,
                began: { y in liftBlock(b.id, fingerY: y, blocks: all) },
                moved: { y in dragMoved(b.id, fingerY: y) },
                ended: { dropBlock(sb) }
            ))
    }

    /// Сама карточка: текст блока на фоне с вырезами под «+», крестик удаления в углу
    private func cardFace(_ b: SermonBlock, sb: Binding<Sermon>) -> some View {
        // у верхнего и нижнего края — вырезы под кружок «+» с плавным скруглением, а не резким срезом
        let shape = NotchedCard(notch: Self.plusRing / 2, offset: Self.cardGap / 2)
        return BlockRow(block: b, onChange: { updated in
            if let i = sb.wrappedValue.blocks.firstIndex(where: { $0.id == b.id }) {
                sb.wrappedValue.blocks[i] = updated
            }
        }, verseBar: verseBar, onFocus: { on in
            if on { focusedBlock = b.id } else if focusedBlock == b.id { focusedBlock = nil }
        }, onFormatting: { on in
            withAnimation(.snappy(duration: 0.3)) {
                if on { formatting = b.id } else if formatting == b.id { formatting = nil }
            }
        })
        .id("\(b.id)-\(rev[b.id] ?? 0)")
        // снизу чуть больше: в середину нижнего края заходит вырез вокруг «+»
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 22)
        .background { CardBackdrop(type: b.type, notch: Self.plusRing / 2, offset: Self.cardGap / 2) }
        .contentShape(shape)
        .overlay(alignment: .topTrailing) {
            Button {
                // запись для «Отменить» делает сама привязка проповеди
                withAnimation(.snappy(duration: 0.25)) { sb.wrappedValue.blocks.removeAll { $0.id == b.id } }
            } label: {
                // значок основного цвета; кружок — белый на цветной карточке, светло-серый на стихе (как в макете)
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .heavy))
                    .foregroundStyle(Color.primary.opacity(0.85))
                    .frame(width: 26, height: 26)
                    .background(Color.closeFill(b.type), in: Circle())
                    .padding(10)
                    .contentShape(Rectangle())
            }
            // .plain — иначе система красит значок в цвет акцента
            .buttonStyle(.plain)
            .accessibilityLabel("Удалить блок")
        }
    }

    /// Кнопка «+» между карточками блоков: небольшой спокойный кружок, не спорит с текстом.
    /// Нажатие — меню «Стих / Свой текст / Заметка для себя»; когда сюда тянут блок — кружок цвета акцента со стрелкой
    private func inserter(after: String?, before: String? = nil) -> some View {
        InserterVisibility {
        Menu {
            addMenu(after: after, before: before)
        } label: {
            let hot = dropGap == gapKey(after, before)
            ZStack {
                // место под кружок — вырезы в самих карточках (NotchedCard); здесь только размер нажатия
                Color.clear
                    .frame(width: Self.plusRing, height: Self.plusRing)
                Circle()
                    .fill(hot ? Color.accentColor : Color(.secondarySystemGroupedBackground))
                    .frame(width: hot ? 32 : 30, height: hot ? 32 : 30)
                Image(systemName: hot ? "arrow.down" : "plus")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(hot ? Color.white : Color.secondary)
            }
            .animation(.snappy(duration: 0.2), value: hot)
            .contentShape(Circle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("Добавить блок")
        // сюда можно перетащить блок (зажать и перенести)
        .dropDestination(for: String.self) { items, _ in
            guard let b = items.first else { return false }
            moveBlock(b, after: after, before: before)
            return true
        } isTargeted: { dropGap = $0 ? gapKey(after, before) : (dropGap == gapKey(after, before) ? nil : dropGap) }
        }
    }

    /// Колонка карточек блоков с «+» на стыках; взятая пальцем карточка висит над колонкой
    @ViewBuilder
    private func blocksColumn(_ blocks: [SermonBlock], sb: Binding<Sermon>) -> some View {
        let byId = Dictionary(blocks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let shown = (dragOrder ?? blocks.map(\.id)).compactMap { byId[$0] }
        VStack(spacing: Self.cardGap) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, b in
                blockCell(b, index: i, count: shown.count, sb: sb, all: blocks)
            }
        }
        // висящая карточка: идёт ровно за пальцем, без запаздывания
        .overlay(alignment: .topLeading) {
            if let did = dragId, let b = byId[did], let f = frames[did] {
                cardFace(b, sb: sb)
                    // у висящей карточки вырезов нет
                    .environment(\.inserterHidden, true)
                    .frame(width: f.width, height: f.height)
                    .scaleEffect(1.03)
                    .shadow(color: .black.opacity(0.3), radius: 18, y: 8)
                    .offset(x: f.minX, y: dragCenter - f.height / 2)
                    .allowsHitTesting(false)
            }
        }
        .background(BlocksScrollFinder(auto: auto))
        .coordinateSpace(.named("blocks"))
        .sensoryFeedback(.impact(weight: .medium), trigger: dragId != nil)
        .sensoryFeedback(.selection, trigger: swapTick)
        .padding(.vertical, Self.plusRing / 2 + Self.cardGap / 2)
    }

    /// Одна карточка в колонке: «+» над первой и под каждой; взятая пальцем — пустое место (сама висит над колонкой)
    private func blockCell(_ b: SermonBlock, index i: Int, count: Int, sb: Binding<Sermon>, all: [SermonBlock]) -> some View {
        let lifted = dragId == b.id
        let half = Self.plusRing / 2 + Self.cardGap / 2
        return VStack(spacing: Self.cardGap) {
            card(b, sb: sb, all: all)
                .overlay(alignment: .top) {
                    if i == 0 { inserter(after: nil, before: b.id).offset(y: -half) }
                }
                .overlay(alignment: .bottom) {
                    inserter(after: b.id).offset(y: half)
                }
            // стих оформляют — под блоком панель шириной с блок
            if formatting == b.id {
                FormatBar(model: verseBar, inline: true)
                    .transition(barTransition)
            }
        }
            // пока тянут блок или оформляют стих — «+» не мешают
            .environment(\.inserterHidden, dragId != nil || formatting != nil)
            .opacity(lifted ? 0.001 : 1)
            // карточка выше — поверх следующей (её «+» не прячется)
            .zIndex(Double(count - i))
    }

    var body: some View {
        if let sb = binding {
            let s = sb.wrappedValue
            // не системный список, а колонка карточек: в списке все блоки лежали одной строкой, и зажатие поднимало
            // её целиком (все карточки и «+» разом); здесь зажатие поднимает только одну карточку
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(spacing: 0) {
                        TextField("Название", text: sb.title)
                            .font(.headline)
                            .modifier(FormRow())
                        Divider().padding(.leading, 16)
                        TextField("Подзаголовок", text: Binding(get: { s.subtitle ?? "" }, set: { sb.wrappedValue.subtitle = $0 }))
                            .modifier(FormRow())
                        Divider().padding(.leading, 16)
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
                            .modifier(FormRow())
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().padding(.leading, 16)
                        DatePicker("Дата", selection: Binding(
                            get: { PlanLogic.day0(s.date ?? PlanLogic.localDate()) },
                            set: { sb.wrappedValue.date = PlanLogic.localDate($0) }
                        ), displayedComponents: .date)
                        .modifier(FormRow())
                    }
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 26, style: .continuous))

                    Text("Блоки")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16)
                        .padding(.top, 22)
                        .padding(.bottom, s.blocks.isEmpty ? 8 : 0)
                    if s.blocks.isEmpty {
                        Menu { addMenu(after: nil) } label: {
                            Label("Добавить первый блок", systemImage: "plus.circle.fill")
                                .modifier(FormRow())
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                        }
                    } else {
                        // карточки почти вплотную; «+» — на стыках, поверх краёв карточек (над первой, между ними и под
                        // последней): новый блок встаёт ровно в это место
                        blocksColumn(s.blocks, sb: sb)
                    }

                    VStack(spacing: 0) {
                        Button { if let n = sermons.duplicate(id) { copyId = n } } label: {
                            Label("Сделать копию", systemImage: "doc.on.doc")
                                .modifier(FormRow())
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        Divider().padding(.leading, 52)
                        Button(role: .destructive) { askDelete = true } label: {
                            Label { Text("Удалить проповедь") } icon: { Image(systemName: "trash") }
                                .modifier(FormRow())
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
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
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .padding(.top, 22)
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 40)
            }
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            // пока тянут блок — экран не прокручивается под пальцем
            .scrollDisabled(dragId != nil)
            // размер текста блоков — плавно (не ступенями системного размера шрифта)
            .environment(\.sermonScale, CGFloat(zoom) / 100)
            .simultaneousGesture(pinch, including: .all)
            .sensoryFeedback(.selection, trigger: zoom == 70 || zoom == 200)
            .scrollDismissesKeyboard(.interactively)
            .onTapGesture {
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
            .navigationTitle(s.title.isEmpty ? "Проповедь" : s.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // «Кафедра» — главное действие: ровно по центру панели, кнопка чтения со значком раскрытой Библии
                // (как «Библия» в нижнем меню), цветом акцента
                ToolbarItem(placement: .principal) {
                    NavigationLink {
                        PulpitView(id: id)
                    } label: {
                        // круглая стеклянная кнопка своего вида: стиль .glassProminent в центре панели система
                        // рисовала без круга — был виден только значок
                        Image(systemName: "book.fill")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.tint)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Кафедра: читать проповедь крупным текстом")
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarItemGroup(placement: .topBarTrailing) {
                    // отменить и повторить — сразу на панели (неактивная кнопка бледнее); «Поделиться» — в меню «⋯»
                    Button { step(back: true) } label: { Image(systemName: "arrow.uturn.backward") }
                        .disabled(undo.isEmpty)
                        .accessibilityLabel("Отменить")
                    Button { step(back: false) } label: { Image(systemName: "arrow.uturn.forward") }
                        .disabled(redo.isEmpty)
                        .accessibilityLabel("Повторить")
                    Menu {
                        ShareLink(item: SermonStore.text(s), preview: SharePreview(s.title.isEmpty ? "Проповедь" : s.title)) {
                            Label("Поделиться", systemImage: "square.and.arrow.up")
                        }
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

/// Выбор темы проповеди: одним блоком «Новая тема», «Без темы» и все темы по алфавиту (свои и готовые вместе); поиск.
/// Тему можно удалить свайпом влево или зажатием — она скрывается из списка (проповеди с ней не меняются)
private struct TopicPickerSheet: View {
    @Environment(\.dismiss) private var dismiss
    let current: String
    /// темы из других проповедей, которых нет в готовом списке
    let custom: [String]
    let onPick: (String) -> Void
    @State private var query = ""
    @State private var creating = false
    @State private var newName = ""
    /// Удалённые темы (через «\n»): не показываются в списке, пока тему не выберут или не создадут снова
    @AppStorage("sermonTopicsHidden") private var hiddenRaw = ""

    private var hidden: Set<String> { Set(hiddenRaw.split(separator: "\n").map(String.init)) }

    /// Созданные темы (через «\n»): остаются в списке, даже когда ни у одной проповеди уже не стоят
    @AppStorage("sermonTopicsOwn") private var ownRaw = ""

    private var saved: Set<String> { Set(ownRaw.split(separator: "\n").map(String.init)) }

    private func setHidden(_ h: Set<String>) {
        hiddenRaw = h.sorted().joined(separator: "\n")
    }

    /// Удалить тему из списка; если она стоит у этой проповеди — проповедь остаётся без темы (окно не закрывается)
    private func remove(_ t: String) {
        withAnimation(.snappy(duration: 0.25)) {
            setHidden(hidden.union([t]))
            ownRaw = saved.subtracting([t]).sorted().joined(separator: "\n")
        }
        if t == current { onPick("") }
    }

    private func fold(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "ё", with: "е") }

    private func matches(_ t: String) -> Bool {
        let q = fold(query.trimmingCharacters(in: .whitespaces))
        return q.isEmpty || fold(t).contains(q)
    }

    private func pick(_ t: String) {
        let name = t.trimmingCharacters(in: .whitespaces)
        // выбрали или создали заново удалённую тему — она возвращается в список
        if hidden.contains(name) { setHidden(hidden.subtracting([name])) }
        // своя тема запоминается — не пропадёт, когда у этой проповеди выберут другую
        if !name.isEmpty && !SermonTopics.presets.contains(name) && !saved.contains(name) {
            ownRaw = saved.union([name]).sorted().joined(separator: "\n")
        }
        onPick(name)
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
        // свои и готовые — одним списком по алфавиту, без удалённых
        let all = Set(custom + SermonTopics.presets + Array(saved) + (current.isEmpty ? [] : [current]))
            .subtracting(hidden)
            .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        let exists = all.contains { fold($0) == fold(q) }
        NavigationStack {
            List {
                Section {
                    Button { newName = q; creating = true } label: { Label("Новая тема…", systemImage: "plus.circle.fill") }
                    if !q.isEmpty && !exists {
                        Button { pick(q) } label: { Label("Создать тему «\(q)»", systemImage: "plus") }
                    }
                    row("", label: String(localized: "Без темы"))
                    ForEach(all.filter(matches), id: \.self) { t in
                        row(t)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button(role: .destructive) { remove(t) } label: { Label("Удалить", systemImage: "trash") }
                            }
                            .contextMenu {
                                Button(role: .destructive) { remove(t) } label: { Label("Удалить тему", systemImage: "trash") }
                            }
                    }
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
    /// перенесённый блок и куда: true — над этой карточкой, false — под ней
    let onDrop: (String, Bool) -> Void
    @State private var height: CGFloat = 1
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = max(1, $0) }
            // карточка поднимается одна и остаётся под пальцем в той точке, за которую её взяли
            .draggable(id)
            // место — там, где отпустили палец: верхняя половина карточки — блок встаёт над ней, нижняя — под ней
            .dropDestination(for: String.self) { items, location in
                guard let b = items.first, b != id else { return false }
                onDrop(b, location.y < height / 2)
                return true
            } isTargeted: { targeted = $0 }
            // карточка, на которую сейчас наведён блок, — в рамке цвета акцента
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .animation(.snappy(duration: 0.2), value: targeted)
    }
}

/// Строка в карточке-форме (название, тема, дата…): поля и высота — как у строки системного списка
private struct FormRow: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
    }
}

/// Карточка блока с вырезами посередине верхнего и нижнего края под кружок «+» (он стоит на стыке карточек).
/// Край карточки плавно переходит в вырез (скругление fillet), углы карточки — скруглены (radius)
struct NotchedCard: Shape {
    /// радиус выреза (половина кружка «+» с полями)
    var notch: CGFloat
    /// на сколько центр кружка за краем карточки (половина щели между карточками)
    var offset: CGFloat
    var radius: CGFloat = 22
    var fillet: CGFloat = 9
    /// Глубина вырезов: 1 — полные, 0 — прямой край (пока блок тянут, «+» скрыты — вырезы плавно разглаживаются)
    var depth: CGFloat = 1

    var animatableData: CGFloat {
        get { depth }
        set { depth = newValue }
    }

    /// Точки края с вырезом у верхней кромки (y = 0), слева направо; центр выреза — cx
    private func notchPoints(_ cx: CGFloat) -> [CGPoint] {
        let R = notch, f = fillet, d = offset
        // центр скругления — на f ниже кромки, касается круга выреза снаружи
        let dy = f + d
        let sx = sqrt(max(0, (R + f) * (R + f) - dy * dy))
        let n = CGPoint(x: cx, y: -d)
        var pts: [CGPoint] = []
        func arc(_ c: CGPoint, _ r: CGFloat, _ a0: CGFloat, _ a1: CGFloat, _ steps: Int = 14) {
            for i in 0...steps {
                let a = a0 + (a1 - a0) * CGFloat(i) / CGFloat(steps)
                pts.append(CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a)))
            }
        }
        let f1 = CGPoint(x: cx - sx, y: f)
        let f2 = CGPoint(x: cx + sx, y: f)
        // левое скругление: от кромки (верх круга) до касания с вырезом
        let t1 = atan2(n.y - f1.y, n.x - f1.x)
        arc(f1, f, -.pi / 2, t1)
        // сам вырез: от левого касания через самую нижнюю точку до правого
        let a1 = atan2(f1.y - n.y, f1.x - n.x)
        let a2 = atan2(f2.y - n.y, f2.x - n.x)
        arc(n, R, a1, a2, 24)
        // правое скругление: от касания с вырезом до кромки
        let t2 = atan2(n.y - f2.y, n.x - f2.x)
        arc(f2, f, t2, -.pi / 2)
        // глубина: все точки выреза прижимаются к кромке (y = 0) — край выпрямляется без рывка
        return pts.map { CGPoint(x: $0.x, y: $0.y * depth) }
    }

    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, r = min(radius, h / 2, w / 2)
        let top = notchPoints(w / 2).map { CGPoint(x: rect.minX + $0.x, y: rect.minY + $0.y) }
        // нижний вырез — зеркально, обход справа налево
        let bottom = notchPoints(w / 2).reversed().map { CGPoint(x: rect.minX + $0.x, y: rect.maxY - $0.y) }
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + r, y: rect.minY))
        top.forEach { p.addLine(to: $0) }
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.maxX, y: rect.minY + r), radius: r)
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX - r, y: rect.maxY), radius: r)
        bottom.forEach { p.addLine(to: $0) }
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY - r), radius: r)
        p.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX + r, y: rect.minY), radius: r)
        p.closeSubpath()
        return p
    }
}

extension Color {
    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor {
        UIColor(red: r / 255, green: g / 255, blue: b / 255, alpha: 1)
    }

    /// Подпись заметки для себя: в светлой теме — тёмно-янтарная (читается на жёлтой карточке),
    /// в тёмной — тёплый жёлтый
    static let noteOrange = Color(UIColor { t in
        t.userInterfaceStyle == .dark ? rgb(255, 204, 64) : rgb(150, 98, 0)
    })
    /// Карточка заметки — плотная жёлтая, как стикер: сразу видно на сером фоне и рядом с белыми стихами
    /// (цвета карточек — из макета в Figma: мягкая заливка, едва заметная кромка, белый кружок крестика)
    static let noteFill = Color(UIColor { t in
        t.userInterfaceStyle == .dark ? rgb(66, 52, 14) : rgb(255, 232, 147)
    })
    /// Кромка заметки — тот же цвет, едва заметно (10 %)
    static let noteEdge = Color(UIColor { t in
        t.userInterfaceStyle == .dark ? rgb(255, 204, 64).withAlphaComponent(0.12) : rgb(214, 160, 0).withAlphaComponent(0.1)
    })
    /// Подпись «Свой текст» — голубая (в светлой теме темнее, чтобы читалась на голубой карточке)
    static let textBlue = Color(UIColor { t in
        t.userInterfaceStyle == .dark ? rgb(120, 180, 255) : rgb(20, 96, 196)
    })
    /// Карточка «Свой текст» — плотная спокойная голубая
    static let textFill = Color(UIColor { t in
        t.userInterfaceStyle == .dark ? rgb(20, 42, 72) : rgb(215, 232, 255)
    })
    /// Кромка «Своего текста» — едва заметно (10 %)
    static let textEdge = Color(UIColor { t in
        t.userInterfaceStyle == .dark ? rgb(120, 180, 255).withAlphaComponent(0.12) : rgb(60, 130, 230).withAlphaComponent(0.1)
    })
    /// Кружок крестика: на цветной карточке — белый (в тёмной теме — светлее карточки), на стихе — светло-серый
    static func closeFill(_ type: String) -> Color {
        type == "note" || type == "text" ? closeOnTint : closeOnVerse
    }
    private static let closeOnTint = Color(UIColor { t in
        t.userInterfaceStyle == .dark ? UIColor.white.withAlphaComponent(0.16) : .white
    })
    private static let closeOnVerse = Color(UIColor { t in
        t.userInterfaceStyle == .dark ? rgb(58, 58, 60) : rgb(239, 239, 239)
    })
}

/// Зажать карточку и вести — системный распознаватель UIKit, как в «Напоминаниях»: пока палец не задержался
/// на 0,35 с, ведёт прокрутка страницы; задержался — карточка поднимается и идёт за пальцем
private struct LiftGesture: UIGestureRecognizerRepresentable {
    let auto: DragAutoScroll
    /// Выключен, пока в карточке поле ввода: долгое нажатие там выделяет слова
    var enabled = true
    let began: (CGFloat) -> Void
    let moved: (CGFloat) -> Void
    let ended: () -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let r = UILongPressGestureRecognizer()
        r.minimumPressDuration = 0.35
        r.isEnabled = enabled
        return r
    }

    func updateUIGestureRecognizer(_ r: UILongPressGestureRecognizer, context: Context) {
        if r.isEnabled != enabled { r.isEnabled = enabled }
    }

    func handleUIGestureRecognizerAction(_ r: UILongPressGestureRecognizer, context: Context) {
        let y = context.converter.location(in: .named("blocks")).y
        switch r.state {
        case .began:
            began(y)
            auto.recognizer = r
            auto.start()
        case .changed:
            moved(y)
        case .ended, .cancelled, .failed:
            auto.stop()
            ended()
        default:
            break
        }
    }
}

/// Прокрутка у края, пока блок тянут: палец у верхнего или нижнего края — список плавно едет сам
/// (чем ближе к краю, тем быстрее), карточку можно донести в любое место длинной проповеди
@MainActor
final class DragAutoScroll: NSObject {
    weak var scrollView: UIScrollView?
    weak var recognizer: UIGestureRecognizer?
    /// На сколько сдвинулась страница за кадр
    var onScroll: (@MainActor (CGFloat) -> Void)?
    private var link: CADisplayLink?

    func start() {
        guard link == nil else { return }
        let l = CADisplayLink(target: self, selector: #selector(tick(_:)))
        // до 120 Гц на ProMotion: прокрутка идёт так же плавно, как палец
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common)
        link = l
    }

    func stop() {
        link?.invalidate()
        link = nil
        recognizer = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        guard let sv = scrollView, let rec = recognizer else { return }
        // длительность кадра (1/120 или 1/60 с): скорость прокрутки не зависит от частоты экрана
        let frames = CGFloat(max(0.004, min(0.05, link.targetTimestamp - link.timestamp)) * 60)
        // где палец в видимой части страницы (без панелей сверху и снизу)
        let y = rec.location(in: sv).y - sv.contentOffset.y
        let top = sv.adjustedContentInset.top
        let bottom = sv.bounds.height - sv.adjustedContentInset.bottom
        let zone: CGFloat = 90
        var k: CGFloat = 0
        if y < top + zone {
            k = -min(1, (top + zone - y) / zone)
        } else if y > bottom - zone {
            k = min(1, (y - (bottom - zone)) / zone)
        }
        guard k != 0 else { return }
        let minY = -sv.adjustedContentInset.top
        let maxY = max(minY, sv.contentSize.height - sv.bounds.height + sv.adjustedContentInset.bottom)
        let newY = min(max(sv.contentOffset.y + k * abs(k) * 16 * frames, minY), maxY)
        let d = newY - sv.contentOffset.y
        guard abs(d) > 0.01 else { return }
        sv.contentOffset.y = newY
        onScroll?(d)
    }
}

/// Находит UIScrollView, в котором лежит колонка блоков (нужен для прокрутки у края)
private struct BlocksScrollFinder: UIViewRepresentable {
    let auto: DragAutoScroll

    func makeUIView(context: Context) -> FinderView {
        let v = FinderView()
        v.isUserInteractionEnabled = false
        v.auto = auto
        return v
    }

    func updateUIView(_ v: FinderView, context: Context) {
        v.auto = auto
        v.find()
    }

    final class FinderView: UIView {
        weak var auto: DragAutoScroll?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            find()
        }

        func find() {
            var v = superview
            while let cur = v, !(cur is UIScrollView) { v = cur.superview }
            if let sv = v as? UIScrollView { auto?.scrollView = sv }
        }
    }
}

extension EnvironmentValues {
    /// Масштаб текста блоков в редакторе проповеди (1 — 100 %)
    @Entry var sermonScale: CGFloat = 1
    /// Блок тянут пальцем — кнопки «+» между карточками скрыты
    @Entry var inserterHidden: Bool = false
}

/// Фон карточки блока с вырезами под «+»; пока блок тянут (кружки скрыты) — вырезы плавно разглаживаются
private struct CardBackdrop: View {
    let type: String
    let notch: CGFloat
    let offset: CGFloat
    @Environment(\.inserterHidden) private var hidden

    /// Кромка карточки: у заметки и своего текста — своего цвета, у стиха — нет
    private var edge: Color? {
        switch type {
        case "note": Color.noteEdge
        case "text": Color.textEdge
        default: nil
        }
    }

    var body: some View {
        let shape = NotchedCard(notch: notch, offset: offset, depth: hidden ? 0 : 1)
        BlockRow.background(type)
            .clipShape(shape)
            // заметка и свой текст — с кромкой своего цвета (внутрь карточки: половина линии срезается формой)
            .overlay {
                if let edge {
                    shape.stroke(edge, lineWidth: 3).clipShape(shape)
                }
            }
            .animation(.snappy(duration: 0.28), value: hidden)
    }
}

/// Кнопка «+» гаснет, пока блок тянут пальцем
private struct InserterVisibility<C: View>: View {
    @Environment(\.inserterHidden) private var hidden
    @ViewBuilder let content: () -> C

    var body: some View {
        content()
            .opacity(hidden ? 0 : 1)
            .allowsHitTesting(!hidden)
            .animation(.easeOut(duration: 0.15), value: hidden)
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
    /// Общая панель оформления стиха (показывается под блоком) и сигнал «стих оформляют / закончили»
    var verseBar: FormatBarModel?
    var onFocus: (Bool) -> Void = { _ in }
    var onFormatting: (Bool) -> Void = { _ in }
    /// Масштаб текста (двумя пальцами в редакторе)
    @Environment(\.sermonScale) private var k
    @State private var draft = ""
    @State private var loaded = false
    /// Свой текст и заметка: правится (поле ввода) или показывается оформленным
    @State private var editing = false
    /// Стих, который сейчас оформляют (номер строки в блоке)
    @State private var editingVerse: Int?
    private var current: String { loaded ? draft : block.text }

    /// Текст с оформлением (жирный, курсив, подчёркнутый, выделенный цветом) — вместо меток
    private var rendered: AttributedString { SermonStore.formatted(current) }

    /// Цвет вида блока: стих — акцент, заметка — янтарный, свой текст — голубой
    private var tint: Color {
        switch block.type {
        case "verse": Color.accentColor
        case "note": Color.noteOrange
        default: Color.textBlue
        }
    }

    /// Фон карточки: заметка — жёлтая (сразу видно, что не уйдёт в «Поделиться»), свой текст — голубой
    static func background(_ type: String) -> some View {
        ZStack {
            Color(.secondarySystemGroupedBackground)
            // заметка — жёлтая, свой текст — голубой, стих — белый
            if type == "note" { Color.noteFill } else if type == "text" { Color.textFill }
        }
    }

    var body: some View {
        // карточка: сверху маленькая подпись вида (значок + ссылка стиха / «Свой текст» / «Заметка для себя»), под ней текст
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: BlockIcon.of(block.type))
                    .font(.system(size: 13 * k, weight: .semibold))
                Text(label)
                    .font(.system(size: 13 * k, weight: .semibold))
                    .lineLimit(1)
                // место под кнопку «удалить» в углу карточки
                Spacer(minLength: 30)
            }
            .foregroundStyle(tint)
            content
                .font(.system(size: 17 * k))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var label: String {
        switch block.type {
        case "verse": SermonStore.ref(block, full: true)
        case "note": String(localized: "Заметка для себя")
        default: String(localized: "Свой текст")
        }
    }

    /// Строка стиха: оформленный текст; нажатие — оформление (панель над экраном, без клавиатуры)
    @ViewBuilder
    private func verseLine(_ i: Int, _ m: String, number: Int?) -> some View {
        if editingVerse == i {
            HStack(alignment: .top, spacing: 4) {
                if let n = number {
                    Text("\(n)")
                        .font(.system(size: 12 * k, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, 3 * k)
                }
                RichTextEditor(
                    text: m,
                    size: 17 * k,
                    placeholder: "",
                    autofocus: true,
                    formatOnly: true,
                    barModel: verseBar,
                    onChange: { s in setVerseMark(i, s) },
                    onEnd: {
                        onFocus(false)
                        if editingVerse == i {
                            editingVerse = nil
                            onFormatting(false)
                        }
                    },
                    onBegin: { onFocus(true) }
                )
            }
        } else {
            ((number.map { Text("\($0) ").font(.system(size: 12 * k, weight: .semibold)).foregroundColor(.secondary) } ?? Text(""))
                + Text(SermonStore.formatted(m)))
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture {
                    editingVerse = i
                    onFormatting(true)
                }
        }
    }

    /// Новое оформление строки стиха; если оформления не осталось — поле marks убирается
    private func setVerseMark(_ i: Int, _ s: String) {
        let lines = SermonStore.verseTexts(block) ?? [block.text]
        var marks = SermonStore.verseMarked(block)
        guard i < marks.count, SermonStore.plainFmt(s) == lines[i] else { return }
        marks[i] = s
        var b = block
        b.marks = marks == lines ? nil : marks
        onChange(b)
    }

    @ViewBuilder private var content: some View {
        switch block.type {
        case "verse":
            VStack(alignment: .leading, spacing: 6) {
                // стих можно оформить (нажать на него): жирный, курсив, подчёркнутый, маркер; сам текст не меняется
                let lines = SermonStore.verseMarked(block)
                let multi = lines.count > 1 && block.verse != nil
                ForEach(lines.indices, id: \.self) { i in
                    verseLine(i, lines[i], number: multi ? (block.verse ?? 0) + i : nil)
                }
                ForEach((block.alt ?? []).indices, id: \.self) { i in
                    let a = (block.alt ?? [])[i]
                    Text("\(a.n ?? ""): " + (a.t ?? []).map { a.il == true ? Markup.plain($0) : $0 }.joined(separator: " "))
                        .font(.system(size: 13 * k))
                        .foregroundStyle(.secondary)
                }
            }
        default:
            if editing || current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                // поле с оформлением; над клавиатурой — панель форматирования
                RichTextEditor(
                    text: current,
                    size: 17 * k,
                    placeholder: block.type == "note" ? String(localized: "Напишите заметку") : String(localized: "Напишите текст"),
                    autofocus: editing,
                    onChange: { s in
                        loaded = true
                        draft = s
                        var b = block
                        b.text = s
                        onChange(b)
                    },
                    // ушли из поля — текст снова показывается оформленным
                    onEnd: {
                        editing = false
                        onFocus(false)
                    },
                    onBegin: { onFocus(true) }
                )
            } else {
                Text(rendered)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture { editing = true }
            }
        }
    }
}

/// Добавление стиха в проповедь — поиском, как в разделе «Поиск»: ссылка («Ин 3:16», «Ин 3:16-18») или слова
/// («ибо так возлюбил»); результаты появляются по мере набора, нажатие на стих добавляет его в проповедь
private struct AddVerseSheet: View {
    @EnvironmentObject private var store: ModuleStore
    @EnvironmentObject private var panes: PanesStore
    @Environment(\.dismiss) private var dismiss
    let onAdd: ([VerseItem], String) -> Void
    @State private var text = ""
    @State private var hits: [SearchHit] = []
    @State private var searching = false
    @FocusState private var focused: Bool

    private var module: InstalledModule? {
        store.module(panes.primaryModule) ?? store.bibles.first { !$0.online }
    }

    /// Место по ссылке: стих или несколько стихов подряд
    private var refItems: [VerseItem] {
        guard let m = module, let r = RefParser.parse(text) else { return [] }
        // «Ин 3» (без стиха) — с первого стиха; конец не раньше начала
        let first = max(1, r.verse)
        let last = max(first, r.endVerse ?? first)
        return (first...min(last, first + 60)).compactMap { v in
            store.verseText(module: m.id, book: r.book, chapter: r.chapter, verse: v)
                .map { VerseItem(book: r.book, chapter: r.chapter, verse: v, text: $0, moduleId: m.id) }
        }
    }

    private func bookName(_ id: String) -> String {
        module?.books.first { $0.id == id }?.name ?? Books.info(id)?.name ?? id
    }

    private func refTitle(_ items: [VerseItem]) -> String {
        guard let f = items.first, let l = items.last else { return "" }
        return "\(bookName(f.book)) \(f.chapter):\(f.verse)" + (l.verse != f.verse ? "–\(l.verse)" : "")
    }

    var body: some View {
        NavigationStack {
            List {
                let refs = refItems
                if !refs.isEmpty {
                    // ссылка — одной строкой: добавить всё место целиком
                    Section("Место") {
                        Button { add(refs) } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Label(refTitle(refs), systemImage: "book").font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor)
                                Text(refs.map(\.text).joined(separator: " ")).font(.callout).foregroundStyle(.primary).lineLimit(4)
                            }
                            .padding(.vertical, 2)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if searching && hits.isEmpty {
                    Section { HStack(spacing: 10) { ProgressView(); Text("Ищу…").foregroundStyle(.secondary) } }
                }
                if !hits.isEmpty {
                    Section {
                        ForEach(hits.prefix(200), id: \.uid) { h in
                            Button {
                                add([VerseItem(book: h.book, chapter: h.chapter, verse: h.verse, text: h.text, moduleId: module?.id)])
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(bookName(h.book)) \(h.chapter):\(h.verse)")
                                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.accentColor)
                                    Text(SearchEngine.highlighted(h.text, query: text, wholeWord: false))
                                        .font(.callout).foregroundStyle(.primary).lineLimit(3)
                                }
                                .padding(.vertical, 2)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        Text(hits.count > 200 ? "Найдено \(hits.count) — показаны первые 200" : "Найдено: \(hits.count)")
                    }
                } else if !searching && refs.isEmpty && text.trimmingCharacters(in: .whitespaces).count >= 3 {
                    Section { Text("Ничего не нашлось. Попробуйте другие слова или ссылку: «Ин 3:16».").foregroundStyle(.secondary) }
                }
                if text.isEmpty {
                    Section {
                        Text("Введите слова из стиха («ибо так возлюбил») или ссылку («Ин 3:16», «Рим 5:8-10»). Нажмите на стих — он встанет в проповедь.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .top) {
                // строка поиска — над результатами, как в разделе «Поиск»
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Слова из стиха или «Ин 3:16»", text: $text)
                        .focused($focused)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .onSubmit { if refItems.count > 0 { add(refItems) } else if hits.count == 1, let h = hits.first { add([VerseItem(book: h.book, chapter: h.chapter, verse: h.verse, text: h.text, moduleId: module?.id)]) } }
                    if !text.isEmpty {
                        Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 44)
                .background(Color(.secondarySystemGroupedBackground), in: Capsule())
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(Color(.systemGroupedBackground))
            }
            .navigationTitle("Стих в проповедь")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() } }
            }
            // поиск — после короткой паузы в наборе, в фоне: окно не подтормаживает
            .task(id: text) { await search() }
            .onAppear {
                focused = true
                if let m = module { SearchIndex.warm(path: m.path) }
            }
        }
        .presentationDetents([.large])
        // Непрозрачный фон — внутри окна, а не presentationBackground: со своим presentationBackground система в iOS 26 не растягивает окно плавно из «парящего» вида на всю ширину (поднимается, а ширина прибавляется рывком)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    private func search() async {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard q.count >= 3, RefParser.parse(q) == nil, let m = module else {
            hits = []
            searching = false
            return
        }
        searching = true
        try? await Task.sleep(nanoseconds: 250_000_000)
        guard !Task.isCancelled else { return }
        let path = m.path, id = m.id
        let found = await Task.detached(priority: .userInitiated) { () -> [SearchHit] in
            guard let idx = SearchIndex.index(path: path) else { return [] }
            return SearchEngine.run(index: idx, query: q, wholeWord: false, ordered: true, books: nil).map { h in
                var x = h
                x.moduleId = id
                return x
            }
        }.value
        guard !Task.isCancelled else { return }
        hits = found
        searching = false
    }

    private func add(_ items: [VerseItem]) {
        guard let m = module, !items.isEmpty else { return }
        onAdd(items, m.id)
        dismiss()
    }
}

/// «Кафедра»: крупный текст для служения; экран не гаснет
struct PulpitView: View {
    @EnvironmentObject private var sermons: SermonStore
    let id: String
    @AppStorage("pulpitSize") private var size = 28.0
    /// Размер в начале щипка двумя пальцами
    @State private var pinchStart: Double?

    /// Масштаб двумя пальцами: развести — крупнее, свести — мельче (как в «Фото»); границы те же, что у ползунка
    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { v in
                let base = pinchStart ?? size
                if pinchStart == nil { pinchStart = size }
                size = min(60, max(18, (base * v.magnification).rounded()))
            }
            .onEnded { _ in pinchStart = nil }
    }

    var body: some View {
        if let s = sermons.get(id) {
            ScrollView {
                VStack(alignment: .leading, spacing: size * 0.8) {
                    Text(s.title).font(.system(size: size * 1.2, weight: .bold))
                    ForEach(s.blocks) { b in
                        if b.isVerse {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(SermonStore.ref(b, full: true)).font(.system(size: size * 0.7, weight: .semibold)).foregroundStyle(.tint)
                                Text(SermonStore.formatted(SermonStore.verseMarked(b).joined(separator: " "))).font(.system(size: size))
                            }
                        } else if b.type == "note" {
                            // заметка для себя — видна проповеднику, но отличается: мельче, на оранжевой плашке
                            // (в «Поделиться» и PDF она по-прежнему не уходит)
                            VStack(alignment: .leading, spacing: 4) {
                                Label("Заметка", systemImage: "pencil")
                                    .font(.system(size: max(13, size * 0.5), weight: .semibold))
                                    .foregroundStyle(Color.noteOrange)
                                Text(SermonStore.formatted(b.text))
                                    .font(.system(size: size * 0.78))
                                    .foregroundStyle(.primary.opacity(0.85))
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.noteFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        } else {
                            Text(SermonStore.formatted(b.text)).font(.system(size: size))
                        }
                    }
                }
                .padding(20)
            }
            // щипок не мешает прокрутке одним пальцем
            .simultaneousGesture(pinch)
            .sensoryFeedback(.selection, trigger: size == 18 || size == 60)
            .navigationTitle("Кафедра")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .bottomBar) {
                    EdgeSlider(value: $size, range: 18...60, step: 2).frame(width: 200)
                }
            }
            .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        }
    }
}

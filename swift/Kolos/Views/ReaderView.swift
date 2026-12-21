import SwiftUI
import Combine

/// Чтение: одна или несколько панелей (до четырёх) — рядом или друг над другом, у каждой свой перевод, место и история
struct ReaderView: View {
    @EnvironmentObject private var store: ModuleStore
    @EnvironmentObject private var panes: PanesStore
    @EnvironmentObject private var audio: AudioEngine
    @AppStorage("panesStacked") private var stacked = true
    @Environment(\.readerPalette) private var pal
    @State private var showModules = false

    var body: some View {
        NavigationStack {
            Group {
                if panes.panes.isEmpty || store.bibles.isEmpty {
                    ContentUnavailableView {
                        Label("Нет переводов", systemImage: "book")
                    } description: {
                        Text("Скачайте перевод Библии, чтобы начать читать.")
                    } actions: {
                        Button("Выбрать перевод") { showModules = true }
                            .buttonStyle(.borderedProminent)
                    }
                } else if stacked || panes.panes.count == 1 {
                    VStack(spacing: 0) {
                        ForEach(panes.panes) { p in
                            PaneView(paneID: p.id, chrome: panes.chrome)
                            if p.id != panes.panes.last?.id { LinkSeam(link: panes.link, vertical: false) }
                        }
                    }
                } else {
                    HStack(spacing: 0) {
                        ForEach(panes.panes) { p in
                            PaneView(paneID: p.id, chrome: panes.chrome)
                            if p.id != panes.panes.last?.id { LinkSeam(link: panes.link, vertical: true) }
                        }
                    }
                }
            }
            // звено связи окон — на каждом стыке, поверх окон (а не внутри линии толщиной в полпикселя: там первое касание
            // забирал текст соседнего окна, и нажимать приходилось дважды)
            .overlayPreferenceValue(SeamAnchorKey.self) { anchors in
                GeometryReader { g in
                    ForEach(Array(anchors.enumerated()), id: \.offset) { _, a in
                        let r = g[a]
                        LinkChip(link: panes.link).position(x: r.midX, y: r.midY)
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .background(pal.bg.ignoresSafeArea())
            .safeAreaInset(edge: .top) {
                if let s = store.starterStatus {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(s).font(.footnote)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: Capsule())
                }
            }
            .alert("Аудио", isPresented: Binding(get: { audio.message != nil }, set: { if !$0 { audio.message = nil } })) {
                Button("OK") {}
            } message: {
                Text(audio.message ?? "")
            }
            .sheet(isPresented: $showModules) {
                NavigationStack {
                    ModulesList(selected: panes.primaryBinding())
                        .navigationTitle("Переводы")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Готово") { showModules = false }
                            }
                        }
                }
            }
            .onAppear {
                panes.ensureStarted(store)
                if let m = store.module(panes.primaryModule) { SearchIndex.warm(path: m.path) }
                ScrollSync.debugSetup(store: store, panes: panes)
            }
            .onChange(of: store.installed) { _, _ in panes.ensureStarted(store) }
        }
    }
}

/// Одна панель: шапка (перевод, место, история, соседние главы, меню панели) и текст главы
struct PaneView: View {
    @EnvironmentObject private var store: ModuleStore
    @EnvironmentObject private var panes: PanesStore
    @EnvironmentObject private var audio: AudioEngine
    @EnvironmentObject private var plans: PlansStore
    @Environment(\.readerPalette) private var pal
    @State private var planDay: PlanReturn?
    @Environment(\.openSearch) private var openSearch
    @State private var headerH: CGFloat = 52
    /// Панель подстрочника этого окна развёрнута (у каждого окна своя)
    private var ilBar: Bool { panes.ilBar(paneID) }
    private var ilCompact: Bool { panes.panes.count > 1 }
    /// Кнопка «свернуть» панели подстрочника и кнопка фильтра в шапке — одна и та же кнопка, перетекает при скрытии
    @AppStorage("panesStacked") private var stacked = true
    let paneID: UUID
    /// Состояние шапок читают только ChromeWatch-обёртки: смена его не перестраивает текст окна
    let chrome: ChromeState
    @State private var showGoto = UserDefaults.standard.bool(forKey: "debugGoto")
    @State private var showModules = false
    /// Перевод, выбранный в окне: применяется, когда окно закрылось
    @State private var pendingModule: String?
    /// Не @StateObject: смена выделения перестраивает только плашку в шапке (SelSwap), а не всё окно
    @State private var selInfo = SelectionInfo()

    private var pane: PaneState? {
        panes.panes.first { $0.id == paneID }
    }

    var body: some View {
        if let p = pane, let m = store.module(p.moduleId) {
            VStack(spacing: 0) {
                ChapterText(module: m, pane: p, selInfo: selInfo)
                    // шапка лежит поверх текста и сама уходит вверх / возвращается; место под ней в тексте постоянное,
                    // поэтому прокрутку она не двигает. Под ней — мягкий градиент, текст у верхнего края как бы растворяется
                    .overlay(alignment: .top) { chromeOverlay(p, m) }
                    .safeAreaInset(edge: .bottom) {
                        if panes.panes.count == 1 {
                        ChromeWatch(chrome: chrome, id: paneID) { hiddenNow, shift in
                        HStack {
                            Spacer()
                            Button {
                                Task { await audio.listen(store: store, moduleId: p.moduleId, from: Place(book: p.book, chapter: p.chapter, verse: max(1, p.verse))) }
                            } label: { Image(systemName: "headphones").font(.title3) }
                                .accessibilityLabel("Слушать")
                            Spacer()
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .controlSize(.large)
                        .padding(.horizontal, 20)
                        // над мини-проигрывателем — с зазором, кнопка его не касается
                        .padding(.bottom, audio.active ? 16 : 4)
                        .offset(y: hiddenNow && !panes.isLowerPane(paneID) ? shift : 0)
                        .animation(.easeInOut(duration: 0.2), value: hiddenNow)
                        .animation(.spring(response: 0.5, dampingFraction: 0.86), value: audio.active)
                        }
                        }
                    }
            }
            .sheet(item: Binding(get: { planDay }, set: { planDay = $0 })) { r in
                PlanDayView(uid: r.uid, day: r.day)
            }
            .sheet(isPresented: $showGoto) {
                GotoSheet(module: m, recents: panes.recentBooks(), current: p.book) { b, c, v in
                    panes.go(paneID, b, c, v)
                }
            }
            .sheet(isPresented: $showModules, onDismiss: {
                // окно уже закрыто — только теперь перестраиваем панель, окно не «висит» на время перерисовки текста
                if let id = pendingModule {
                    pendingModule = nil
                    if id != p.moduleId { panes.setModule(paneID, id, store) }
                }
            }) {
                NavigationStack {
                    TranslationPicker(current: p.moduleId, active: Set(panes.panes.map(\.moduleId))) { id in
                        pendingModule = id
                        showModules = false
                    }
                    .navigationTitle("Перевод")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Готово") { showModules = false }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
                // Непрозрачный фон — внутри окна, а не presentationBackground: со своим presentationBackground система в iOS 26 не растягивает окно плавно из «парящего» вида на всю ширину (поднимается, а ширина прибавляется рывком)
                .background(Color(.systemGroupedBackground).ignoresSafeArea())
                .presentationDragIndicator(.visible)
            }
        } else {
            Color.clear
        }
    }

    /// «К плану · 2 из 4»: ушли из плана читать дальше — кнопка возвращает на страницу дня
    @ViewBuilder private func planPill(_ p: PaneState) -> some View {
        if panes.panes.first?.id == p.id, let r = plans.returnTo, let plan = plans.plans.first(where: { $0.uid == r.uid }), r.day < plan.readings.count {
            let units = PlanLogic.dayUnits(plan, r.day)
            let done = units.filter { PlanLogic.unitDone(plan, r.day, $0.key) }.count
            HStack(spacing: 4) {
                Button { planDay = r; plans.returnTo = nil } label: {
                    Label("К плану: \(done) из \(units.count)", systemImage: "arrow.uturn.backward")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                }
                Button { plans.returnTo = nil } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.bold)).padding(.trailing, 12).padding(.vertical, 8)
                }
            }
            .buttonStyle(.plain)
            .glassEffect(.regular, in: Capsule())
            .padding(.bottom, 4)
        }
    }

    private func bookName(_ p: PaneState, _ m: InstalledModule) -> String {
        m.books.first { $0.id == p.book }?.short.replacingOccurrences(of: ".", with: "") ?? Books.info(p.book)?.short ?? p.book
    }

    /// Высота шапки: столько оставлено в начале текста (постоянно, чтобы шапка не двигала текст)
    static let headerHeight: CGFloat = 52
    /// Компактная шапка — когда панелей несколько: меньше кнопки, всё в одной строке, плавающих кнопок нет
    static let compactHeaderHeight: CGFloat = 38

    private func chromeOverlay(_ p: PaneState, _ m: InstalledModule) -> some View {
        ChromeWatch(chrome: chrome, id: paneID) { hiddenNow, _ in chromeBody(p, m, hiddenNow) }
    }

    @ViewBuilder private func chromeBody(_ p: PaneState, _ m: InstalledModule, _ hiddenNow: Bool) -> some View {
        // нижняя панель при параллельном чтении: шапка на месте (не прячется), без отступа под строку состояния
        let lower = panes.isLowerPane(paneID)
        // несколько окон: шапки всех окон стоят на месте, при прокрутке уходит только нижнее меню
        let hidden = hiddenNow && !lower && panes.panes.count == 1
        // полоса прочтения лежит под шапкой; когда шапка ушла — поднимается к самому верху экрана.
        // От полосы до верхнего края всегда размытый фон
        let barShown = m.interlinear && ilBar
        // высота фона шапки меняется вместе с панелью подстрочника (плавно, SlidingChrome её анимирует)
        let barH = InterlinearBar.height(ilCompact)
        SlidingChrome(p: hidden ? 1 : 0, headerH: headerH + (barShown ? barH : 0), safeTop: lower ? 0 : Self.safeTop) {
            ZStack(alignment: .topLeading) {
                // панель подстрочника лежит ПОД строкой шапки: при скрытии уезжает вверх за кнопки перевода и книги
                // и растворяется под ними
                if m.interlinear {
                    InterlinearBar(compact: ilCompact, third: m.id == ModuleStore.vulgIL ? nil : "Стронг")
                        .padding(.top, barShown ? headerH : max(0, headerH - barH))
                        .opacity(barShown ? 1 : 0)
                        .allowsHitTesting(barShown)
                }
                VStack(spacing: 0) {
                    header(p, m)
                    planPill(p)
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { headerH = $0 }
            }
            .frame(height: headerH + (barShown ? barH : 0), alignment: .top)
            // одна кнопка на оба положения: в панели — «свернуть», в шапке — «фильтр»; иконка превращается
            // место считается явно (а не matchedGeometryEffect: тот при запуске не успевал пересчитаться, и кнопка
            // вставала поверх кнопки «две панели»). В шапке — сразу слева от неё, в панели — у правого края
            .overlay(alignment: .topLeading) {
                if m.interlinear {
                    GeometryReader { g in
                        let barTop = barShown ? headerH : max(0, headerH - barH)
                        let compact = ilCompact
                        ilToggle.position(ilBar
                            ? (compact ? CGPoint(x: g.size.width - 27, y: barTop + 15) : CGPoint(x: g.size.width - 40, y: barTop + 20))
                            : (compact ? CGPoint(x: g.size.width - 63, y: 19) : CGPoint(x: g.size.width - 88, y: 26)))
                    }
                }
            }
            .animation(InterlinearBar.motion, value: ilBar)
            .allowsHitTesting(!hidden)
        } line: {
            // несколько окон: полоска прочтения только у верхнего окна — у остальных место под текст
            if panes.panes.first?.id == paneID {
                ReadProgress(live: panes.live, id: paneID)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: hidden)
    }

    /// Кнопка панели подстрочника: стоит на месте ilSlot (в панели или в шапке), при переключении переезжает,
    /// а иконка векторно превращается: стрелка «свернуть» ⇄ «фильтр»
    private var ilToggle: some View {
        Button { withAnimation(InterlinearBar.motion) { panes.setIlBar(paneID, !ilBar) } } label: {
            Image(systemName: ilBar ? "chevron.up" : "slider.horizontal.3")
                .contentTransition(.symbolEffect(.replace.magic(fallback: .replace)))
                .chromeCircle(ilCompact ? 30 : 40)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ilBar ? "Свернуть" : "Подстрочник")
    }

    /// Высота системной строки состояния (до края экрана)
    static var safeTop: CGFloat {
        (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.safeAreaInsets.top) ?? 54
    }

    private func header(_ p: PaneState, _ m: InstalledModule) -> some View {
        Group {
            if panes.panes.count > 1 { compactHeader(p, m) } else { fullHeader(p, m) }
        }
    }

    /// Несколько панелей: одна тонкая строка — перевод, место и все кнопки окна значками (без меню «⋯»).
    /// Не помещается (узкие окна столбцами) — строка листается вбок, кнопки не прячутся
    private func compactHeader(_ p: PaneState, _ m: InstalledModule) -> some View {
        ViewThatFits(in: .horizontal) {
            compactRow(p, m)
            ScrollView(.horizontal, showsIndicators: false) { compactRow(p, m) }
        }
        .padding(.vertical, 4)
    }

    private func compactRow(_ p: PaneState, _ m: InstalledModule) -> some View {
        // все стеклянные кнопки строки рисуются одним проходом (по отдельности стекло каждой кнопки считалось
        // заново на каждом кадре — при нескольких окнах это десятки стёкол)
        GlassEffectContainer(spacing: 0) {
        HStack(spacing: 6) {
            SelSwap(info: selInfo, compact: true) { placePill(p, m, compact: true) }
            Spacer(minLength: 2)
            if panes.canBack(paneID) {
                Button { panes.back(paneID) } label: { Image(systemName: "arrow.uturn.backward").chromeCircle(30) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Назад")
            }
            if panes.canForward(paneID) {
                Button { panes.forward(paneID) } label: { Image(systemName: "arrow.uturn.forward").chromeCircle(30) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Вперёд")
            }
            // поиск из шапки этого окна: найденное откроется в нём
            Button {
                panes.markActive(paneID)
                openSearch.run(paneID)
            } label: { Image(systemName: "magnifyingglass").chromeCircle(30) }
                .buttonStyle(.plain)
                .accessibilityLabel("Поиск")
            Button {
                panes.markActive(paneID)
                Task { await audio.listen(store: store, moduleId: p.moduleId, from: Place(book: p.book, chapter: p.chapter, verse: max(1, p.verse))) }
            } label: { Image(systemName: "headphones").chromeCircle(30) }
                .buttonStyle(.plain)
                .accessibilityLabel("Слушать")
            if panes.panes.count < panes.paneLimit {
                Button { panes.addPane(after: paneID, moduleId: p.moduleId) } label: { Image(systemName: "rectangle.split.2x1").chromeCircle(30) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Добавить панель")
            }
            if m.interlinear && !ilBar {
                // место кнопки фильтра подстрочника (она в ilToggle) — сразу перед «Закрыть»
                Color.clear.frame(width: 30, height: 30)
            }
            Button { panes.closePane(paneID) } label: { Image(systemName: "xmark").chromeCircle(30) }
                .buttonStyle(.plain)
                .accessibilityLabel("Закрыть панель")
        }
        }
        .padding(.horizontal, 12)
    }

    /// Перевод и место — одна плашка из двух половин с тонкой чертой между ними: нажатие на перевод открывает
    /// переводы, на место — книги и главы
    private func placePill(_ p: PaneState, _ m: InstalledModule, compact: Bool) -> some View {
        let pad: CGFloat = compact ? 12 : 16
        return HStack(spacing: 0) {
            Button { panes.markActive(paneID); showModules = true } label: {
                Text(m.shortName)
                    .font(compact ? .subheadline.weight(.semibold) : .headline)
                    .fixedSize()
                    .padding(.leading, pad)
                    .padding(.trailing, pad - 4)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Перевод: \(m.shortName)")
            Rectangle()
                .fill(Color.primary.opacity(0.18))
                .frame(width: 1, height: compact ? 14 : 18)
                .allowsHitTesting(false)
            Button { panes.markActive(paneID); showGoto = true } label: {
                HStack(spacing: compact ? 4 : 5) {
                    LiveTitle(live: panes.live, id: paneID, name: bookName(p, m), chapter: p.chapter, fallback: max(p.verse, 1))
                    Image(systemName: "chevron.down").font((compact ? Font.caption2 : Font.caption).weight(.bold))
                }
                .font(compact ? .subheadline.weight(.semibold) : .headline)
                .padding(.leading, pad - 4)
                .padding(.trailing, pad)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.primary)
        .frame(height: compact ? 30 : 40)
        .glassEffect(.regular.interactive(), in: Capsule())
        // несколько окон: рамка у того, с которым работали последним, — туда откроется найденное в поиске
        .overlay { if compact { ActiveRing(active: panes.active, id: paneID, first: panes.panes.first?.id) } }
    }

    private func fullHeader(_ p: PaneState, _ m: InstalledModule) -> some View {
        GlassEffectContainer(spacing: 0) {
        HStack(spacing: 8) {
            SelSwap(info: selInfo, compact: false) { placePill(p, m, compact: false) }
            Spacer(minLength: 4)
            if panes.canBack(paneID) {
                Button { panes.back(paneID) } label: { Image(systemName: "arrow.uturn.backward").chromeCircle() }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Назад")
            }
            if panes.canForward(paneID) {
                Button { panes.forward(paneID) } label: { Image(systemName: "arrow.uturn.forward").chromeCircle() }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Вперёд")
            }
            if panes.panes.count > 1 {
                Button { panes.closePane(paneID) } label: { Image(systemName: "xmark").chromeCircle() }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Закрыть панель")
            }
            if m.interlinear && !ilBar {
                // место кнопки фильтра; сама кнопка — в ilToggle (переезжает сюда из панели)
                Color.clear.frame(width: 40, height: 40)
            }
            Button { panes.addPane(after: paneID, moduleId: p.moduleId) } label: { Image(systemName: "rectangle.split.2x1").chromeCircle() }
                .buttonStyle(.plain)
                .disabled(panes.panes.count >= panes.paneLimit)
                .opacity(panes.panes.count >= panes.paneLimit ? 0.4 : 1)
                .accessibilityLabel("Добавить панель")
        }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 6)
    }
}

/// Стык окон: тонкая линия. Окна связаны — линия цвета акцента и мягко светится (видно, что окна «сшиты»)
/// Выделение стихов окна — для шапки: число выделенных и просьба снять выделение
final class SelectionInfo: ObservableObject {
    @Published var count = 0
    let clearRequests = PassthroughSubject<Void, Never>()
}

/// Пока выделены стихи, вместо плашки «перевод | место» — «× N стихов»: нажатие снимает выделение
struct SelSwap<Pill: View>: View {
    @ObservedObject var info: SelectionInfo
    let compact: Bool
    @ViewBuilder let pill: () -> Pill

    var body: some View {
        if info.count > 0 {
            Button { info.clearRequests.send() } label: {
                HStack(spacing: compact ? 5 : 7) {
                    Image(systemName: "xmark").font((compact ? Font.caption : Font.subheadline).weight(.bold))
                    Text("Выделено: \(info.count)")
                }
                .font(compact ? .subheadline.weight(.semibold) : .headline)
                .padding(.horizontal, compact ? 12 : 16)
                .frame(height: compact ? 30 : 40)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.primary)
            .glassEffect(.regular.interactive(), in: Capsule())
            .accessibilityLabel("Снять выделение")
            .transition(.opacity)
        } else {
            pill().transition(.opacity)
        }
    }
}

struct LinkSeam: View {
    @ObservedObject var link: PaneLink
    let vertical: Bool

    var body: some View {
        ZStack {
            Rectangle().fill(Color(.separator))
            Rectangle()
                .fill(Color.accentColor.opacity(0.7))
                .opacity(link.on ? 1 : 0)
        }
        .frame(width: vertical ? 1 : nil, height: vertical ? nil : 1)
        .animation(.easeInOut(duration: 0.35), value: link.on)
        .allowsHitTesting(false)
        // где стык — для звена поверх окон
        .anchorPreference(key: SeamAnchorKey.self, value: .bounds) { [$0] }
    }
}

/// Положения стыков окон (звено встаёт ровно на линию)
struct SeamAnchorKey: PreferenceKey {
    static let defaultValue: [Anchor<CGRect>] = []
    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) { value += nextValue() }
}

/// Звено на стыке окон: связаны — круглое стекло цвета акцента с белым звеном; отдельно — прозрачное стекло с разорванным
/// звеном; окна на одной главе, но не связаны — звено пульсирует (можно сравнивать). Одно нажатие — связать или разъединить.
struct LinkChip: View {
    @EnvironmentObject private var panes: PanesStore
    @ObservedObject var link: PaneLink

    var body: some View {
        let suggest = !link.on && panes.canLink
        Button { panes.toggleLink() } label: {
            // плоская «ручка» ровно на линии: тонкая, почти не занимает места и не спорит с шапкой нижнего окна
            ZStack {
                Image(systemName: "link")
                    .font(.system(size: 10, weight: .heavy))
                    .foregroundStyle(link.on ? Color.white : (suggest ? Color.accentColor : Color.secondary))
                    .symbolEffect(.pulse, isActive: suggest)
                if !link.on {
                    Capsule()
                        .fill(suggest ? Color.accentColor.opacity(0.6) : Color.secondary)
                        .frame(width: 1.4, height: 14)
                        .rotationEffect(.degrees(-45))
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: 40, height: 20)
            .background {
                Capsule()
                    .fill(link.on ? Color.accentColor : Color(.secondarySystemBackground))
                    .overlay(Capsule().strokeBorder(link.on ? Color.clear : Color(.separator), lineWidth: 0.5))
                    .shadow(color: .black.opacity(0.12), radius: 3, y: 1)
            }
            .frame(width: 56, height: 36) // нажимается шире видимой ручки
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: link.on)
        .sensoryFeedback(.impact(weight: .light), trigger: link.on)
        .accessibilityLabel(link.on ? "Окна листаются вместе. Разъединить" : "Окна листаются отдельно. Связать")
    }
}

/// Рамка вокруг плашки окна, с которым работали последним (нет отметки — у первого окна)
struct ActiveRing: View {
    @ObservedObject var active: ActivePane
    let id: UUID
    let first: UUID?

    var body: some View {
        if (active.id ?? first) == id {
            Capsule()
                .stroke(Color.accentColor.opacity(0.85), lineWidth: 1.5)
                .allowsHitTesting(false)
                .transition(.opacity)
        }
    }
}

/// Насколько потянули за край главы (в точках): по нему показывается подсказка, а при отпускании — переход к соседней главе
@MainActor
final class PullState: ObservableObject {
    /// Сколько тянуть, чтобы глава сменилась: чуть больше прежних 70 — быстрая прокрутка не листает главу случайно
    static let threshold: CGFloat = 92
    private(set) var bottom: CGFloat = 0
    private(set) var top: CGFloat = 0
    /// Для подсказки: меняется плавно вместе с пальцем (перерисовывается только сама подсказка)
    @Published private(set) var bottomShown: CGFloat = 0
    @Published private(set) var topShown: CGFloat = 0
    /// Уже «Отпустите» — вибрация один раз при переходе через порог (без звука)
    private var bottomReady = false
    private var topReady = false
    private let haptic = UIImpactFeedbackGenerator(style: .medium)

    private func crossed(_ v: CGFloat, _ was: inout Bool) {
        let now = v >= Self.threshold
        if now && !was { haptic.impactOccurred() } else if !now && v > 20 && !was { haptic.prepare() }
        was = now
    }

    // значение меняется на каждом кадре прокрутки: подсказку оповещаем, только когда оно правда изменилось
    // (иначе при нескольких панелях каждая из них перерисовывалась на каждом кадре)
    func setBottom(_ v: CGFloat) {
        guard v != bottom else { return }
        bottom = v
        bottomShown = v
        crossed(v, &bottomReady)
        #if DEBUG
        if v > 5 { SyncTrace.write("P,bottom,\(v)") }
        #endif
    }

    func setTop(_ v: CGFloat) {
        guard v != top else { return }
        top = v
        topShown = v
        crossed(v, &topReady)
    }
}

/// Подсказка у края (как «Новый чат» в ChatGPT): кольцо заполняется вслед за пальцем, под ним — что откроется.
/// Кольцо замкнулось — можно отпускать (вибрация — в PullState)
struct PullHint: View {
    @ObservedObject var state: PullState
    let next: Bool
    let label: (kind: String, name: String)?
    @Environment(\.readerPalette) private var pal

    var body: some View {
        let v = next ? state.bottomShown : state.topShown
        // появляется, когда текст отъехал настолько, что кольцо с подписью помещается в открывшийся промежуток
        // (раньше вылезало поверх заголовка главы); заполняется до порога смены главы
        let start: CGFloat = 48
        if v > start, let label {
            let ready = v >= PullState.threshold
            let progress = min(1, max(0, (v - start) / (PullState.threshold - start)))
            let k = min(1, (v - start) / 16)
            // стоит посередине открывшегося промежутка (кольцо с подписью — около 60 пт)
            let shift = max(0, (v - 60) / 2)
            VStack(spacing: 8) {
                ZStack {
                    Circle()
                        .stroke(pal.muted.opacity(0.25), lineWidth: 3.5)
                    Circle()
                        .trim(from: 0, to: progress)
                        .stroke(pal.accent, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: next ? "arrow.up" : "arrow.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(pal.accent)
                        .opacity(ready ? 1 : 0)
                        .scaleEffect(ready ? 1 : 0.5)
                }
                .frame(width: 34, height: 34)
                .scaleEffect(ready ? 1.08 : 1)
                Text(ready ? "Отпустите" : label.name)
                    .font(.subheadline.weight(ready ? .semibold : .regular))
                    .foregroundStyle(ready ? pal.text : pal.muted)
                    .lineLimit(1)
                    .contentTransition(.opacity)
            }
            .fixedSize()
            .opacity(k)
            .offset(y: next ? -shift : shift)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: ready)
            .allowsHitTesting(false)
        }
    }
}

/// Следит за тем, спрятаны ли шапка и нижнее меню, и перерисовывает только своё содержимое (шапку, кнопку «Слушать»),
/// а не всё окно с текстом
struct ChromeWatch<Content: View>: View {
    @ObservedObject var chrome: ChromeState
    let id: UUID
    @ViewBuilder let content: (Bool, CGFloat) -> Content

    var body: some View {
        content(chrome.hidden[id] == true, chrome.bottomShift)
    }
}

/// Шапка, полоска прочтения и размытый фон двигаются одним анимируемым значением p (0 — шапка на месте, 1 — ушла):
/// шапка уезжает за верхний край, полоска всё время висит под ней и останавливается у верха экрана, размытие — до полоски
struct SlidingChrome<Header: View, Line: View>: View, Animatable {
    @Environment(\.readerPalette) private var pal
    var p: CGFloat
    var headerH: CGFloat
    let safeTop: CGFloat
    let header: Header
    let line: Line

    init(p: CGFloat, headerH: CGFloat, safeTop: CGFloat, @ViewBuilder header: () -> Header, @ViewBuilder line: () -> Line) {
        self.p = p
        self.headerH = headerH
        self.safeTop = safeTop
        self.header = header()
        self.line = line()
    }

    /// Анимируются и уход шапки (p), и её высота (появилась или скрылась панель подстрочника)
    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(p, headerH) }
        set {
            p = newValue.first
            headerH = newValue.second
        }
    }

    var body: some View {
        let travel = headerH + safeTop + 12
        let shift = p * travel
        let lineY = max(0, headerH - shift)
        ZStack(alignment: .top) {
            // сплошной цвет на 5% серее фона страницы (в тёмной теме — на 5% светлее), без размытия
            ZStack {
                Rectangle().fill(pal.bg)
                Rectangle().fill(pal.text.opacity(0.05))
            }
                .frame(height: safeTop + lineY)
                .offset(y: -safeTop)
                .allowsHitTesting(false)
            header
                .offset(y: -shift)
            line
                .offset(y: lineY)
                .allowsHitTesting(false)
        }
    }
}

/// Какое окно слова / Стронга открыть. Отдельный объект: его смена перерисовывает только StudySheets, а не главу
enum StudySheet: Identifiable {
    case word(WordRequest)
    case dict(DictRequest)

    var id: String {
        switch self {
        case .word(let r): return "w" + r.id.uuidString
        case .dict(let r): return "d" + r.id.uuidString
        }
    }
}

@MainActor
final class StudyRequests: ObservableObject {
    @Published var sheet: StudySheet?
    var openedAt = Date.distantPast
    /// Окно на экране (в том числе пока уезжает вниз после закрытия)
    private var onScreen = false
    /// Нажали другое слово, пока прежнее окно ещё уезжало: SwiftUI в это время новое окно не показывает
    /// (запрос терялся — приходилось ждать и нажимать снова). Откроем сразу, как только прежнее закроется
    private var pending: StudySheet?
    /// Модули — чтобы до показа окна слова узнать, не один ли у него словарь (тогда сразу статья)
    weak var store: ModuleStore?

    /// Окно статьи для выбранного у слова словаря
    static func dict(_ r: WordRequest, _ moduleId: String, _ key: String) -> StudySheet {
        var d = DictRequest(text: r.text, strongs: r.strongs, morph: r.morph, book: r.book, chapter: r.chapter, verse: r.verse)
        d.preselect = (moduleId, key)
        d.wordIndex = r.wordIndex
        d.origWord = r.origWord
        return .dict(d)
    }

    func open(_ s: StudySheet) {
        var s = s
        // словарь по слову один — сразу его статья, окно выбора словаря не показываем
        if case .word(let r) = s, let store, let e = WordSheet.directEntry(store: store, req: r) {
            s = Self.dict(r, e.moduleId, e.key)
        }
        if sheet == nil && onScreen {
            pending = s
            // страховка: если система не сообщила о закрытии — всё равно открыть, окна не должны «застрять»
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, self.pending?.id == s.id, self.sheet == nil else { return }
                self.pending = nil
                self.onScreen = false
                self.sheet = s
            }
        } else {
            sheet = s
        }
    }

    func appeared() { onScreen = true }

    func dismissed() {
        onScreen = false
        guard let p = pending else { return }
        pending = nil
        DispatchQueue.main.async { [weak self] in self?.sheet = p }
    }
}

/// Окна слова: список словарей у слова → статья (выбор строки закрывает список и открывает статью)
struct StudySheets: View {
    @ObservedObject var req: StudyRequests
    @EnvironmentObject private var store: ModuleStore
    var onOpenRef: (String, Int, Int) -> Void

    var body: some View {
        Color.clear
            .sheet(item: $req.sheet, onDismiss: { req.dismissed() }) { s in
                sheetContent(s).onAppear { req.appeared() }
            }
            .onAppear { req.store = store }
    }

    @ViewBuilder private func sheetContent(_ s: StudySheet) -> some View {
                switch s {
                case .word(let r):
                    WordSheet(req: r) { moduleId, key in
                        req.sheet = StudyRequests.dict(r, moduleId, key)
                    }
                case .dict(let r):
                    DictionarySheet(req: r) { b, c, v in
                        req.sheet = nil
                        onOpenRef(b, c, v)
                    }
                }
    }
}

/// Кнопки шапки и панели подстрочника — одной высоты: плашка и круг по 40 пт, стекло iOS 26
extension View {
    func chromePill(compact: Bool = false) -> some View {
        self
            .foregroundStyle(.primary)
            .padding(.horizontal, compact ? 12 : 16)
            .frame(height: compact ? 30 : 40)
            .contentShape(Capsule())
            .glassEffect(.regular.interactive(), in: Capsule())
    }

    func chromeCircle(_ size: CGFloat = 40) -> some View {
        self
            .font(.system(size: size * 0.43, weight: .medium))
            .foregroundStyle(.primary)
            .frame(width: size, height: size)
            .contentShape(Circle())
            .glassEffect(.regular.interactive(), in: Circle())
    }
}

/// Идёт ли сейчас прокрутка пальцем (без перерисовки при записи)
final class PhaseBox {
    var user = false
}

/// Тонкая полоска вверху панели: сколько прочитано книги
struct ReadProgress: View {
    @ObservedObject var live: LivePlace
    let id: UUID

    var body: some View {
        let v = min(1, max(0, live.progress[id] ?? 0))
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Rectangle().fill(Color.secondary.opacity(0.15))
                Rectangle().fill(Color.accentColor).frame(width: g.size.width * v)
            }
        }
        .frame(height: 3)
        .animation(.easeOut(duration: 0.3), value: v)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// «Ин 3:16» в шапке: стих — верхний видимый, меняется при прокрутке
struct LiveTitle: View {
    @ObservedObject var live: LivePlace
    let id: UUID
    let name: String
    let chapter: Int
    let fallback: Int

    var body: some View {
        Text("\(name) \(live.chapter[id] ?? chapter):\(live.verse[id] ?? fallback)").font(.headline).fixedSize()
    }
}

struct ChapterCache {
    let key: String
    let verses: [Verse]
    let heads: [Int: String]
    let xcounts: [Int: Int]
    let icounts: [Int: Int]
    let attr: [Int: NSAttributedString]
}

/// Ссылочный ящик: запись в него при построении экрана не вызывает перерисовку. Готовый текст по главам
/// (в сплошном тексте книги на экране бывает несколько глав; держим немного последних)
final class CacheBox {
    var chapters: [Int: ChapterCache] = [:]
}

/// Строка сплошного текста книги: заголовок главы, стих (или блок сплошного текста) и просвет после главы
struct BookRow: Identifiable {
    enum Kind { case title, verse, end }
    let id: Int
    let chapter: Int
    let verse: Int
    let kind: Kind
}

/// Раскладка книги: номера строк всех глав (сами главы строятся, когда до них доходит прокрутка)
final class BookBox {
    var key = ""
    var chapters: [Int] = []
    var counts: [Int: Int] = [:]
    var rows: [BookRow] = []
}

/// Что было нажато в главе, которая ещё не текущая: сначала она становится текущей, потом выполняется нажатие
enum PendingTap {
    case tap(URL?, Int)
    case double(Int)
    case long(Int)
}

/// Служебное состояние прокрутки — без перерисовки при записи
final class NavBox {
    /// Глава сменилась от прокрутки (а не переходом): к стиху прокручивать не нужно
    var silent = false
    var pending: PendingTap?
    /// Шапка: где была прокрутка в прошлый раз и сколько набралось в одну сторону
    var chromeLastY: CGFloat = 0
    var chromeAcc: CGFloat = 0
    /// Для какой главы идёт отсчёт «глава прочитана»
    var readingChapter = 0
    /// Отсчёт «глава прочитана» (в ящике: запись в @State перестраивала весь текст, когда конец главы появлялся на экране)
    var readTask: Task<Void, Never>?
}

/// Какие строки сейчас на экране — без перерисовки при записи
final class IdsBox {
    var ids: [Int] = []
}

/// Комментарии по стихам (для текста под стихом): собираются один раз на главу
final class CommBox {
    var maps: [String: [Int: [CommentaryItem]]] = [:]
}

struct StrongRequest: Identifiable {
    let id = UUID()
    let key: String
}

enum StudyPanel: Identifiable {
    case commentary(Int)
    case commentaryOf(Int, String)
    case xrefs(Int)
    case compare(Int)
    case interlinear(Int)
    case illustrations(Int)
    case collect(Int)
    case guide(Int)
    case manuscripts(Int)
    case variants(Int)

    var id: String {
        switch self {
        case .commentary(let v): return "c\(v)"
        case .commentaryOf(let v, let m): return "co\(v)-\(m)"
        case .xrefs(let v): return "x\(v)"
        case .compare(let v): return "v\(v)"
        case .interlinear(let v): return "i\(v)"
        case .illustrations(let v): return "p\(v)"
        case .collect(let v): return "k\(v)"
        case .guide(let v): return "g\(v)"
        case .manuscripts(let v): return "m\(v)"
        case .variants(let v): return "r\(v)"
        }
    }
}

/// Текст главы: нажатие выбирает стих, двойное — делает любимым; внизу — панель действий
struct ChapterText: View {
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject private var store: ModuleStore
    @EnvironmentObject private var marks: MarksStore
    @EnvironmentObject private var panes: PanesStore
    @EnvironmentObject private var plans: PlansStore
    @EnvironmentObject private var sermons: SermonStore
    @EnvironmentObject private var audio: AudioEngine
    let module: InstalledModule
    let pane: PaneState
    /// Шапка окна: сколько стихов выделено и «снять выделение» (там вместо перевода и места — «× N»)
    var selInfo: SelectionInfo? = nil

    @AppStorage("fontSize") private var fontSize = 19.0
    @AppStorage("lineHeight") private var lineHeight = 1.45
    @AppStorage("showVerseNumbers") private var showNumbersSet = true
    @AppStorage("showStrongs") private var showStrongsSet = false
    @AppStorage("showXrefs") private var showXrefsSet = true
    @AppStorage("showIllustrations") private var showIllusSet = true
    /// «Как книга» (как во Flutter): сплошной текст без номеров стихов, Стронга, значков ссылок и иллюстраций
    @AppStorage("bookMode") private var bookMode = false
    private var showNumbers: Bool { showNumbersSet && !bookMode }
    private var showStrongs: Bool { showStrongsSet && !bookMode }
    private var showXrefs: Bool { showXrefsSet && !bookMode }
    private var showIllus: Bool { showIllusSet && !bookMode }
    /// Комментарии в тексте (как во Flutter): пусто — все установленные, иначе список номеров модулей (JSON)
    @AppStorage("inlineCommentaries") private var inlineRaw = ""
    @AppStorage("commentView") private var commentView = "tag"
    @AppStorage("commentaryFontSize") private var commentaryFontSize = 19.0
    @State private var expandedComm: Set<String> = []
    /// перевод по сети (API.Bible): глава приходит, когда её открывают
    @State private var onlineTick = 0
    @State private var onlineErr: String?
    @State private var commBox = CommBox()
    /// Сплошной текст книги: все главы книги одной лентой, глава за главой без переключения
    @State private var bookBox = BookBox()
    /// Несколько панелей: окно глав [winStart … winStart + winTail], построенных сразу (положения стихов точные — на них
    /// держится синхронная прокрутка). Окно растёт вниз, когда текст доходит до его конца: следующая глава идёт сразу
    /// за этой, без переходов
    @State private var winStart = 0
    @State private var winTail = 1
    @State private var idsBox = IdsBox()
    @State private var nav = NavBox()
    /// текст уже поставлен на нужное место (до этого прокрутка скрыта, чтобы не мелькало начало книги)
    @State private var positioned = false

    @AppStorage("fontFamily") private var fontFamily = "system"
    @AppStorage("fontWeight") private var fontWeight = 400.0
    @AppStorage("verseSpacing") private var verseSpacing = 0.55
    @AppStorage("verseNumPos") private var verseNumPos = "sup"
    @AppStorage("showHeadings") private var showHeadings = true
    /// Режим «Страницы»: стих, который не помещается, — по строкам («line») или целиком на следующую («verse»)
    @AppStorage("pageVerseBreak") private var pageVerseBreak = "line"
    @AppStorage("headingColor") private var headingColor = HeadingStyle.defaultColor
    @AppStorage("headingSize") private var headingSize = HeadingStyle.defaultSize
    @AppStorage("continuousVerses") private var continuousSet = false
    private var continuous: Bool { continuousSet || bookMode }
    /// Сплошной текст: толкования к стиху — значком с числом после стиха (как параллельные места)
    @AppStorage("continuousComments") private var continuousComments = true
    @AppStorage("textMargin") private var textMargin = 14.0
    @AppStorage("ilGloss") private var ilGloss = true
    @AppStorage("ilOrig") private var ilOrig = true
    @AppStorage("ilStrong") private var ilStrong = true
    /// Панель подстрочника (фильтр строк) развёрнута под шапкой. Свёрнута — места под неё в тексте нет: иначе при
    /// синхронной прокрутке стихи подстрочника вставали ниже, чем в остальных окнах
    private var ilBar: Bool { panes.ilBar(pane.id) }
    private var ilInset: CGFloat { module.interlinear && ilBar ? InterlinearBar.height(panes.panes.count > 1) : 0 }
    @Environment(\.readerPalette) private var pal
    @AppStorage("theme") private var theme = "system"
    @State private var cacheBox = CacheBox()
    @State private var selected: Set<Int> = []
    @AppStorage("hideOnScroll") private var hideOnScroll = true
    @AppStorage("readingStyle") private var readingStyle = "scroll"
    @AppStorage(SelAction.storageKey) private var selActionsRaw = ""
    @State private var editSelBar = false
    @State private var pull = PullState()
    @State private var touchScroll = PhaseBox()
    @State private var flashVerse = 0
    /// Ступень затухания найденных слов (0 — полные, 1…2 — бледнеют, потом убираются): плашки рисуются в тексте,
    /// поэтому плавность — три коротких шага за 0,2 с
    @State private var flashStage = 0
    @State private var flashToken = 0
    /// Номер перехода, который уже обработан сменой места (повторный переход на то же место обрабатывается отдельно)
    @State private var handledJump = 0
    /// Переход из поиска: в подсвеченном стихе ещё и найденные слова
    @State private var flashWords = ""
    @State private var flashWhole = false
    @State private var collectItems: [MarkItem] = []
    @State private var req = StudyRequests()
    @State private var paneWidth: CGFloat = 400
    @State private var paneHeight: CGFloat = 700
    @State private var partVerse: Int?
    @State private var partFrom: Int?
    @State private var partTo: Int?
    @State private var noteVerse: Int?
    @State private var noteText = ""
    @State private var imageReq: ImageRequest?
    /// «В проповедь»: окно выбора проповеди
    @State private var sermonPick: SermonPick?
    @State private var panel: StudyPanel?
    @State private var toast: String?
    @State private var pinchBase: Double?
    /// Щипок в режиме «Страницы»: страницы масштабируются напрямую (см. PinchBox)
    @State private var zoomBox = PinchBox()
    @State private var gestures = ReaderGestures()

    private var book: String { pane.book }

    /// Свежие действия для жестов UIKit (вызывается при каждой перестройке экрана)
    private func bindGestures() -> Bool {
        gestures.onSwipe = { dx, dy, x0, width in
            // свайп влево — следующая глава, вправо — предыдущая. Чтобы не срабатывал случайно: только явный
            // горизонтальный жест (не меньше 80 пт и в 2,5 раза больше, чем по вертикали), не от самого края экрана
            // (там системные жесты) и не во время выделения
            // в сплошном тексте книги глав «по страницам» нет — свайп ничего не листает
            guard !bookOn, selected.isEmpty, partVerse == nil,
                  x0 > 24, x0 < width - 24,
                  abs(dx) >= 80, abs(dx) > abs(dy) * 2.5 else { return }
            panes.step(pane.id, dx < 0 ? 1 : -1, module: module)
        }
        gestures.onPinch = { state, scale in
            switch state {
            case .began:
                pinchBase = fontSize
            case .changed:
                fontSize = (min(40, max(13, (pinchBase ?? fontSize) * Double(scale))) * 2).rounded() / 2 // шаг 0,5: не каждый кадр жеста
            default:
                pinchBase = nil
            }
        }
        return true
    }
    private var chapter: Int { pane.chapter }
    private var focus: Int { pane.verse }

    /// Название книги в тексте — то, что записано в самом модуле (у греческого — греческое, у английского — английское)
    private func textBookName(_ id: String) -> String {
        guard let b = module.books.first(where: { $0.id == id }) else { return Books.info(id)?.rawName ?? id }
        return b.native.isEmpty ? BookLocale.fallbackName(id, raw: b.rawName, language: module.language) : b.native
    }

    private var bookName: String { textBookName(book) }

    var body: some View {
        let d = chapterData()
        let verses = d.verses
        let _ = bindGestures()
        let book1 = bookOn
        Group {
        if readingStyle == "pages" {
            pagedView(d)
        } else {
        ScrollViewReader { proxy in
            ScrollView {
                Group {
                    if book1 {
                        // сплошной текст книги: все главы подряд, глава за главой, без переключения. Строки строятся
                        // по мере прокрутки; вверху и внизу книги — переход к соседней книге
                        bookList
                    } else {
                        // несколько панелей: все стихи главы строятся сразу — их положения точные и не «плывут»
                        // при прокрутке (на этом держится синхронная прокрутка, см. ScrollSync)
                        VStack(alignment: .leading, spacing: fontSize * verseSpacing) { rows(d) }
                            .scrollTargetLayout()
                    }
                }
                .environment(\.layoutDirection, Bidi.isRTLLang(module.language) ? .rightToLeft : .leftToRight)
                // меню стиха появляется плавно, и стихи под ним плавно опускаются (и поднимаются, когда оно уходит)
                .animation(.snappy(duration: 0.3), value: menuAnchor)
                .background(ScrollFinder(sync: panes.scrollSync, paneID: pane.id, gestures: gestures))
                .padding(.horizontal, textMargin)
                .padding(.vertical, ReaderStyle.textTop)
            }
            .contentMargins(.top, headerTop + ilInset, for: .scrollContent)
            // отступ под панелью подстрочника меняется сразу, без пружины: анимация пересчитывала бы раскладку всей главы
            .animation(nil, value: ilInset)
            // пока текст не поставлен на нужное место — прокрутка невидима (иначе на кадр мелькает начало книги)
            .opacity(book1 && !positioned ? 0 : 1)
            .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.3) { ids in
                idsBox.ids = ids
                if book1 {
                    // строки книги: глава × 1000 + стих; 0 — заголовок главы, 999 — просвет после главы
                    if let top = ids.filter({ $0 > 0 && $0 % 1000 != 0 && $0 % 1000 != 999 }).min() {
                        let c = top / 1000
                        panes.setLive(pane.id, top % 1000, chapter: c)
                        updateProgress(c, top % 1000, bookBox.counts[c] ?? 1)
                    }
                } else if let top = ids.filter({ $0 > 0 }).min() {
                    panes.setLive(pane.id, top)
                    updateProgress(chapter, top, verses.count)
                }
            }
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y + $0.contentInsets.top }) { _, y in
                trackChrome(y)
            }
            // несколько панелей (там глава по-прежнему одна): потянули за конец главы вверх (или за начало вниз)
            // и отпустили — открывается соседняя глава
            .onScrollGeometryChange(for: CGFloat.self, of: { $0.contentOffset.y + $0.containerSize.height - $0.contentSize.height - $0.contentInsets.bottom }) { _, over in
                if !book1 { pull.setBottom(max(0, bottomOver(fallback: over))) }
            }
            .onScrollGeometryChange(for: CGFloat.self, of: { -($0.contentOffset.y + $0.contentInsets.top) }) { _, over in
                if !book1 { pull.setTop(max(0, over)) }
            }
            .onScrollPhaseChange { old, new in
                touchScroll.user = (new == .interacting || new == .decelerating)
                // нажатия на слова — не во время прокрутки и ещё полсекунды после неё
                let moving: (ScrollPhase) -> Bool = { $0 == .interacting || $0 == .decelerating || $0 == .animating }
                if moving(new) { TapGate.scrolling() } else if moving(old) { TapGate.scrollEnded() }
                // книга: остановились — глава верхнего стиха становится текущей (заголовок, закладки, выделение)
                if book1 && new == .idle { settleChapter() }
                guard !book1, old == .interacting, new != .interacting else { return }
                if max(pull.bottom, bottomOver(fallback: 0)) >= PullState.threshold {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    panes.step(pane.id, 1, module: module)
                } else if pull.top >= PullState.threshold {
                    UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                    panes.step(pane.id, -1, module: module, atEnd: true)
                }
            }
            .overlay(alignment: .bottom) { if !book1 { PullHint(state: pull, next: true, label: neighbour(1)).padding(.bottom, 10) } }
            // сверху — под шапкой (и панелью подстрочника), а не за ними
            .overlay(alignment: .top) {
                if !book1 {
                    PullHint(state: pull, next: false, label: neighbour(-1))
                        .padding(.top, headerTop + ilInset + 10)
                }
            }
            .background { ReaderBackdrop(pal: pal) }
            .onAppear {
                if winStart == 0 { winStart = chapter }
                syncWindowFlag()
                scroll(proxy, initial: true)
                // открыли книгу переходом (закладка, поиск, ссылка) — стих подсвечивается
                if let j = panes.lastJump, j.id == pane.id, Date().timeIntervalSince(j.at) < 3 { flash() }
                // проверка на симуляторе: -debugWord YES открывает окно слова «Бог»
                if UserDefaults.standard.bool(forKey: "debugWord"), req.sheet == nil {
                    req.sheet = .word(WordRequest(text: "Бог", strongs: ["H430"], morph: [], book: book, chapter: chapter, verse: 1))
                }
                // -debugSelect YES: выделен первый стих (панель действий)
                // -debugPanel guide | interlinear: окно «Всё о стихе» или подстрочник к стиху -debugSelectVerse (для снимков магазина)
                if let p = UserDefaults.standard.string(forKey: "debugPanel"), panel == nil {
                    let v = max(1, UserDefaults.standard.integer(forKey: "debugSelectVerse"))
                    panel = p == "guide" ? .guide(v) : (p == "interlinear" ? .interlinear(v) : nil)
                }
                if UserDefaults.standard.bool(forKey: "debugSelect") {
                    let n = UserDefaults.standard.integer(forKey: "debugSelectVerse")
                    selected = [n > 0 ? n : 1]
                }
            }
            .onChange(of: windowMode) { _, _ in
                // открыли или закрыли вторую панель: текст перестраивается — остаёмся на том же месте
                winStart = chapter
                winTail = 1
                syncWindowFlag()
                DispatchQueue.main.async { scroll(proxy, initial: true) }
            }
            .onDisappear { panes.scrollSync.windowPanes.remove(pane.id) }
            .onChange(of: panes.jumpSeq) { _, seq in repeatJump(seq, proxy: proxy) }
            .onChange(of: "\(chapter)|\(focus)") { old, _ in
                handledJump = panes.jumpSeq
                // глава сменилась от прокрутки книги — текст уже там, где надо
                if nav.silent {
                    nav.silent = false
                    return
                }
                let sameChapter = old.split(separator: "|").first.flatMap { Int($0) } == chapter
                // переход в главу вне окна — окно ставится на неё, текст прокручивается после раскладки
                if windowMode, chapter < winFirst || chapter > winFirst + winTail {
                    winStart = chapter
                    winTail = 1
                    DispatchQueue.main.async {
                        scroll(proxy, initial: false, animated: false)
                        flash()
                    }
                    return
                }
                scroll(proxy, initial: false, animated: sameChapter || !book1)
                // перешли к стиху (закладка, ссылка, поиск) — он подсвечивается на пару секунд
                flash()
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { paneWidth = $0 }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { paneHeight = $0 }
        // книга — один экран на всю книгу (смена главы его не пересоздаёт); при нескольких панелях — экран на главу
        // смена «сплошного текста» перестраивает экран целиком (иначе часть строк оставалась в прежнем виде до перезапуска)
        .id(book1 ? "\(module.id)|\(book)|\(continuous)" : "\(module.id)|\(book)|\(chapter)|\(continuous)")
        }
        }
        // два пальца: размер букв (в режиме «Страницы»; при прокрутке — через ReaderGestures)
        .simultaneousGesture(
            MagnifyGesture()
                .onChanged { g in
                    if pinchBase == nil { pinchBase = fontSize }
                    let base = pinchBase ?? fontSize
                    if readingStyle == "pages" {
                        // страницы растягиваются картинкой — мгновенно; размер букв запишем, когда отпустят пальцы
                        zoomBox.host?.setZoom(min(40 / base, max(13 / base, g.magnification)))
                    } else {
                        fontSize = (min(40, max(13, base * g.magnification)) * 2).rounded() / 2
                    }
                }
                .onEnded { g in
                    if readingStyle == "pages", let base = pinchBase {
                        let z = min(40 / base, max(13 / base, g.magnification))
                        zoomBox.host?.holdZoomUntilRebuild()
                        fontSize = (base * z * 2).rounded() / 2
                    }
                    pinchBase = nil
                },
            including: readingStyle == "pages" ? .all : .subviews
        )
        .safeAreaInset(edge: .bottom) {
            // сплошной текст: панель внизу; иначе она стоит между стихами, под последним выделенным
            if !selected.isEmpty && (continuous || readingStyle == "pages") {
                selectionBar(verses)
            }
        }
        .sheet(isPresented: Binding(get: { noteVerse != nil }, set: { if !$0 { noteVerse = nil } })) {
            noteEditor
        }
        .onChange(of: selected) { _, new in
            if !new.isEmpty { panes.markActive(pane.id) } // выделили стих в этом окне — оно «главное»
            selInfo?.count = new.count
        }
        .onReceive(selInfo?.clearRequests.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) { _ in selected = [] }
        .onChange(of: "\(book)|\(chapter)") { _, _ in // и смена книги с тем же номером главы (Ин 3 → Быт 3) сбрасывает выделение
            selected = []
            endPart()
            // нажали в главе, которая ещё не была текущей, — теперь она текущая, выполняем само нажатие
            if let p = nav.pending {
                nav.pending = nil
                run(p)
            }
        }
        .overlay(alignment: .top) {
            if let t = toast {
                Text(t)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: Capsule())
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.default, value: toast)
        .task(id: "\(module.id)|\(book)|\(chapter)|\(onlineTick)") { await loadOnline() }
        .background(StudySheets(req: req) { b, c, v in
            // место из словаря: из первой панели — во второй, из остальных — в самой панели
            if panes.index(pane.id) == 0 {
                panes.openSecond(from: pane.id, b, c, v)
            } else {
                panes.go(pane.id, b, c, v)
            }
        })
        .sheet(item: $imageReq) { r in
            VerseImageSheet(text: r.text, ref: r.ref)
        }
        .sheet(isPresented: $editSelBar) {
            NavigationStack {
                SelBarSettingsView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Готово") { editSelBar = false } } }
            }
        }
        .sheet(item: $sermonPick) { p in
            SermonPickerSheet(onPick: p.onPick)
        }
        .sheet(item: $panel) { p in
            switch p {
            case .commentary(let v):
                CommentarySheet(book: book, chapter: chapter, verse: v)
            case .commentaryOf(let v, let m):
                CommentarySheet(book: book, chapter: chapter, verse: v, moduleId: m)
            case .xrefs(let v):
                XrefsSheet(module: module, book: book, chapter: chapter, verse: v) { b, c, vv in
                    panes.openSecond(from: pane.id, b, c, vv)
                }
            case .compare(let v):
                CompareSheet(book: book, chapter: chapter, verses: selected.isEmpty ? [v] : selected.sorted())
            case .interlinear(let v):
                InterlinearSheet(book: book, chapter: chapter, verse: v, moduleId: module.id)
            case .illustrations(let v):
                IllustrationsSheet(book: book, chapter: chapter, verse: v)
            case .collect:
                CollectSheet(items: collectItems) { show("Добавлено в подборку «\($0)»") }
            case .guide(let v):
                VerseGuideSheet(module: module, book: book, chapter: chapter, verse: v) { b, c, vv in
                    panes.openSecond(from: pane.id, b, c, vv)
                }
            case .manuscripts(let v):
                ManuscriptsSheet(book: book, chapter: chapter, verse: v)
            case .variants(let v):
                VariantsSheet(book: book, chapter: chapter, verse: v)
            }
        }
    }

    /// Режим «Страницы»: глава листается страницами, как в «Книгах»
    private func pagedView(_ d: ChapterCache) -> some View {
        let common = pagedCommon
        let il = module.interlinear
        return PagedChapter(
            text: il ? NSAttributedString() : pagedNS(d, common),
            key: "\(module.id)|\(book)|\(chapter)|\(fontSize)|\(lineHeight)|\(fontFamily)|\(fontWeight)|\(showNumbers)|\(showStrongs)|\(verseNumPos)|\(continuous)|\(showHeadings)|\(pageVerseBreak == "verse" || panes.panes.count > 1)|\(headingColor)|\(headingSize)|\(textMargin)|\(verseSpacing)|\(il ? "\(ilGloss)\(ilOrig)\(ilStrong)" : "")|\(common?.hashValue ?? 0)",
            focus: focus,
            wholeVerses: pageVerseBreak == "verse" || panes.panes.count > 1,
            insets: UIEdgeInsets(top: 14 + headerTop + ilInset, left: textMargin + 6, bottom: 34, right: textMargin + 6),
            pageColor: UIColor(pal.bg),
            onTap: { url, vn in tapped(url, vn) },
            onDouble: { vn in doubleTapped(d.verses.first { $0.num == vn }) },
            onLong: { vn in longPressed(vn) },
            selecting: !selected.isEmpty || partVerse != nil,
            onPage: { verse, page, total, user in
                panes.setLive(pane.id, verse)
                if user { panes.pageSync.turned(pane.id, book: book, chapter: chapter, verse: verse) }
                panes.live.progress[pane.id] = (Double(chapter - 1) + Double(page - 1) / Double(max(1, total))) / Double(max(1, module.books.first { $0.id == book }?.chapters ?? 1))
            },
            onEdge: { dir in
                DispatchQueue.main.async { panes.step(pane.id, dir, module: module, atEnd: dir < 0) }
            },
            paneID: pane.id,
            sync: panes.pageSync,
            blocks: il ? pagedBlocks(d, common) : nil,
            blockSpacing: fontSize * verseSpacing,
            zoomBox: zoomBox
        )
        .background { ReaderBackdrop(pal: pal) }
        // перешли к стиху (закладка, ссылка, поиск) — подсветка: стих, а из поиска — ещё и найденные слова
        .onAppear {
            if let j = panes.lastJump, j.id == pane.id, Date().timeIntervalSince(j.at) < 3 { flash() }
        }
        .onChange(of: panes.jumpSeq) { _, seq in
            DispatchQueue.main.async {
                guard seq != handledJump, let j = panes.lastJump, j.id == pane.id else { return }
                handledJump = seq
                flash()
            }
        }
        .onChange(of: "\(chapter)|\(focus)") { _, _ in
            handledJump = panes.jumpSeq
            flash()
        }
        // озвучка идёт — страница переворачивается к звучащему стиху (во всех окнах); ушла в другую главу — окно за ней
        .onChange(of: audio.current) { old, new in
            guard audio.active, let n = new else { return }
            if n.book == book && n.chapter == chapter {
                panes.pageSync.followAudio(pane.id, verse: n.verse)
            } else if let o = old, o.book == book, o.chapter == chapter {
                panes.go(pane.id, n.book, n.chapter, n.verse, record: false)
            }
        }
    }

    /// Вся глава одним текстом для разбивки на страницы: заголовки разделов и стихи (отдельными абзацами или сплошным текстом)
    /// Стихи, которые есть во всех окнах этой главы (режим «Страницы» при нескольких окнах): остальные не показываются ни
    /// в одном окне. Нет общих (или один перевод без текста) — nil, показываем всё
    private var pagedCommon: Set<Int>? {
        guard readingStyle == "pages", panes.panes.count > 1 else { return nil }
        var common: Set<Int>?
        for p in panes.panes where p.book == book && p.chapter == chapter {
            let nums = Set(store.verseNumbers(module: p.moduleId, book: book, chapter: chapter).filter { $0 >= 1 && $0 < 999 })
            common = common.map { $0.intersection(nums) } ?? nums
        }
        if let c = common, c.isEmpty { return nil }
        return common
    }

    /// Подстрочный перевод на страницах: название главы, заголовки разделов и стихи столбиками — блоками
    private func pagedBlocks(_ d: ChapterCache, _ common: Set<Int>?) -> [PageBlock] {
        let verses = d.verses.filter { common?.contains($0.num) ?? true }
        guard let first = verses.first else { return [] }
        var out: [PageBlock] = []
        out.append(PageBlock(id: 0, verse: first.num, keepWithNext: true, view: AnyView(chapterTitleFor(book, chapter).padding(.bottom, 4))))
        for v in verses {
            if showHeadings, let h = d.heads[v.num] {
                out.append(PageBlock(id: out.count, verse: v.num, keepWithNext: true, view: AnyView(headingText(h).padding(.horizontal, 6))))
            }
            out.append(PageBlock(id: out.count, verse: v.num, keepWithNext: false, view: AnyView(interlinearPaged(v, d))))
        }
        return out
    }

    /// Стих подстрочника для страницы — так же, как в ленте (часть стиха, любимые, подсветка выделения)
    private func interlinearPaged(_ v: Verse, _ d: ChapterCache) -> some View {
        let c = chapter
        let selecting = !selected.isEmpty || partVerse != nil
        let isFav = marks.isFavorite(MarksStore.key(book, c, v.num))
        let favPart = isFav ? favPartRange(c, v.num) : nil
        let selPart = partRange(v.num)
        return InterlinearVerse(
            verse: v, fontSize: fontSize, fontFamily: fontFamily, fontWeight: fontWeight, lineHeight: lineHeight,
            showNumber: showNumbers, numberColor: pal.verseNum, textColor: pal.text, accent: pal.accent,
            showGloss: ilGloss, showOrig: ilOrig, showStrong: ilStrong,
            favorite: isFav,
            xrefs: d.xcounts[v.num] ?? 0, illus: d.icounts[v.num] ?? 0,
            mark: { wi in
                if let r = selPart, r.contains(wi) { return pal.accent.opacity(0.24) }
                if let r = favPart, r.contains(wi) { return Color(hex: 0xd9475e).opacity(0.2) }
                return nil
            },
            onTap: { url, vn in act(c, .tap(url, vn)) },
            onDouble: { _ in act(c, .double(v.num)) },
            onLong: { vn in act(c, .long(vn)) },
            selecting: selecting,
            views: nil
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(background(c, v.num), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func pagedNS(_ d: ChapterCache, _ common: Set<Int>?) -> NSAttributedString {
        let out = NSMutableAttributedString()
        let base = uiFont(fontSize)
        let ink = UIColor(pal.text)
        func para(_ spacing: CGFloat, before: CGFloat = 0) -> NSParagraphStyle {
            let ps = NSMutableParagraphStyle()
            ps.lineSpacing = fontSize * (lineHeight - 1)
            ps.paragraphSpacing = spacing
            ps.paragraphSpacingBefore = before
            return ps
        }
        if let first = d.verses.first {
            if chapter == 1 {
                out.append(NSAttributedString(string: bookName + "\n", attributes: [
                    .font: uiFont(fontSize * 0.9, 600), .foregroundColor: UIColor(pal.muted), .aobVerse: first.num, .paragraphStyle: para(2),
                ]))
            }
            out.append(NSAttributedString(string: chapterTitleText + "\n", attributes: [
                .font: uiFont(fontSize * 2.1, 800), .foregroundColor: ink, .aobVerse: first.num, .paragraphStyle: para(fontSize * 0.5),
            ]))
        }
        for v in d.verses {
            if showHeadings, let h = d.heads[v.num] {
                out.append(NSAttributedString(string: h + "\n", attributes: [
                    .font: uiFont(fontSize * headingSize, max(fontWeight, 600)),
                    .foregroundColor: UIColor(HeadingStyle.color(headingColor, pal)), .aobVerse: v.num,
                    .paragraphStyle: para(6, before: out.length > 0 ? 10 : 0),
                ]))
            }
            let part = NSMutableAttributedString(attributedString: attributedNS(v, chapter, xrefs: d.xcounts[v.num] ?? 0, illus: d.icounts[v.num] ?? 0, number: true, numberLink: true))
            let full = NSRange(location: 0, length: part.length)
            // звучащий и выделенный стих — одна цельная скруглённая плашка, а не ступенчатая заливка по строкам
            if let bgc = continuousBackground(chapter, v.num) { part.addAttribute(.aobPlate, value: PlateStyle(UIColor(bgc), radius: 8, inflate: 3), range: full) }
            part.addAttribute(.paragraphStyle, value: para(continuous ? 0 : fontSize * verseSpacing), range: full)
            out.append(part)
            out.append(NSAttributedString(string: continuous ? " " : "\n", attributes: [.font: base, .aobVerse: v.num, .paragraphStyle: para(continuous ? 0 : fontSize * verseSpacing)]))
        }
        return out
    }

    /// Строки главы: стихи (или сплошные блоки) и метка конца главы
    /// «Глава N» («Псалом N»); у первой главы над ним — название книги
    private var chapterTitleText: String {
        BookLocale.chapterTitle(book: book, chapter: chapter, module: module)
    }

    private var chapterTitle: some View { chapterTitleFor(book, chapter) }

    private func chapterTitleFor(_ b: String, _ c: Int) -> some View {
        let name = textBookName(b)
        return VStack(alignment: .leading, spacing: 2) {
            if c == 1 {
                Text(name)
                    .font(ReadingFonts.font(fontFamily, size: fontSize * 0.9, weight: 600))
                    .foregroundStyle(pal.muted)
            }
            Text(verbatim: BookLocale.chapterTitle(book: b, chapter: c, module: module))
                .font(ReadingFonts.font(fontFamily, size: fontSize * 2.1, weight: 800))
                .foregroundStyle(pal.text)
        }
        .padding(.horizontal, 6)
        .padding(.top, fontSize * 0.3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
    }

    /// Где стоит меню стиха (под каким стихом и какое): меняется — меню и стихи под ним сдвигаются с анимацией
    private var menuAnchor: String { "\(partVerse ?? 0)|\(selected.max() ?? 0)" }

    private var menuTransition: AnyTransition {
        // и появление, и исчезновение одинаковые: меню вырастает из места под стихом и так же в него сворачивается
        .opacity.combined(with: .scale(scale: 0.94, anchor: .top))
    }

    /// Номер строки: в книге — глава × 1000 + стих (0 — заголовок главы), в одной главе — номер стиха
    private func rowID(_ c: Int, _ n: Int) -> Int { bookOn ? c * 1000 + n : n }

    /// Одна глава (несколько панелей, перевод по сети): заголовок, стихи, конец главы
    @ViewBuilder private func rows(_ d: ChapterCache) -> some View {
        let verses = d.verses
        let views = panes.scrollSync.views(pane.id)
        if !verses.isEmpty { chapterTitle.id(0) }
        if continuous && !module.interlinear {
            // сплошной текст: стихи идут подряд, разрыв — только у заголовков разделов
            ForEach(blocks(verses, d.heads)) { blk in blockRow(chapter, blk, d, views: views) }
        } else {
            ForEach(verses) { v in verseRow(chapter, v, d, views: views) }
        }
        if verses.isEmpty {
            if module.online {
                if let e = onlineErr {
                    Text(e).foregroundStyle(pal.muted).multilineTextAlignment(.center)
                } else {
                    HStack(spacing: 8) { ProgressView(); Text("Загрузка…").foregroundStyle(pal.muted) }
                }
            } else {
                Text("В этом переводе нет такой главы.")
                    .foregroundStyle(pal.muted)
            }
        } else if module.online {
            let c = store.onlineCopyright(module.id)
            if !c.isEmpty { Text(c).font(.system(size: 11.5)).foregroundStyle(pal.muted).padding(.top, 12) }
        }
        // конец главы на экране и прошло достаточно времени — глава прочитана (записывается в историю
        // и засчитывается в планы). Именно видимость при прокрутке: при нескольких панелях все строки строятся сразу
        Color.clear.frame(height: 1)
            .onScrollVisibilityChange { visible in
                if visible { startReading(chapter, count: verses.count) } else { nav.readTask?.cancel() }
            }
    }

    /// Блок сплошного текста главы c
    private func blockRow(_ c: Int, _ blk: VerseBlock, _ d: ChapterCache, views: VerseViews?) -> some View {
        VStack(alignment: .leading, spacing: ReaderStyle.rowSpacing) {
            if let h = blk.heading, showHeadings { headingText(h) }
            VerseTextView(
                text: continuousNS(c, blk, d.xcounts, d.icounts),
                verse: blk.id,
                onTap: { url, vn in act(c, .tap(url, vn)) },
                onDouble: { vn in act(c, .double(vn)) },
                onLong: { vn in act(c, .long(vn)) },
                selecting: c == chapter && (!selected.isEmpty || partVerse != nil),
                views: views
            )
            .padding(-VerseTextView.bleed)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .id(rowID(c, blk.id))
    }

    /// Стих главы c. Выделение, часть стиха и панель действий — только у текущей главы; подсветка, любимые,
    /// закладки — у всех глав книги
    private func verseRow(_ c: Int, _ v: Verse, _ d: ChapterCache, views: VerseViews?) -> some View {
        let cur = c == chapter
        let selecting = cur && (!selected.isEmpty || partVerse != nil)
        return VStack(alignment: .leading, spacing: ReaderStyle.rowSpacing) {
            if showHeadings, let h = d.heads[v.num] { headingText(h).padding(.horizontal, ReaderStyle.rowInsetH) }
            Group {
                if module.interlinear {
                    // подстрочный перевод: слова столбиками «перевод / оригинал / Стронг»
                    let isFav = marks.isFavorite(MarksStore.key(book, c, v.num))
                    // часть стиха в любимых — ищется один раз на стих, а не на каждое слово
                    let favPart = isFav ? favPartRange(c, v.num) : nil
                    let selPart = cur ? partRange(v.num) : nil
                    InterlinearVerse(
                        verse: v, fontSize: fontSize, fontFamily: fontFamily, fontWeight: fontWeight, lineHeight: lineHeight,
                        showNumber: showNumbers, numberColor: pal.verseNum, textColor: pal.text, accent: pal.accent,
                        showGloss: ilGloss, showOrig: ilOrig, showStrong: ilStrong,
                        favorite: isFav,
                        xrefs: d.xcounts[v.num] ?? 0, illus: d.icounts[v.num] ?? 0,
                        chapter: c,
                        mark: { wi in
                            if let r = selPart, r.contains(wi) { return pal.accent.opacity(0.24) }
                            if let r = favPart, r.contains(wi) { return Color(hex: 0xd9475e).opacity(0.2) }
                            return nil
                        },
                        onTap: { url, vn in act(c, .tap(url, vn)) },
                        onDouble: { _ in act(c, .double(v.num)) },
                        onLong: { vn in act(c, .long(vn)) },
                        selecting: selecting,
                        views: views
                    )
                } else {
                    VerseTextView(
                        text: d.attr[v.num] ?? NSAttributedString(),
                        verse: v.num,
                        onTap: { url, vn in act(c, .tap(url, vn)) },
                        onDouble: { _ in act(c, .double(v.num)) },
                        onLong: { vn in act(c, .long(vn)) },
                        selecting: selecting,
                        views: views
                    )
                    .padding(-VerseTextView.bleed)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, ReaderStyle.rowInsetH)
            .padding(.vertical, ReaderStyle.rowInsetV)
            .background(background(c, v.num), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .animation(.easeInOut(duration: 0.2), value: cur && flashVerse == v.num)
            .overlay(alignment: .topTrailing) {
                if marks.isBookmarked(book, c, v.num) {
                    Image(systemName: "bookmark.fill").font(.caption).foregroundStyle(.orange)
                        .allowsHitTesting(false)
                }
            }
            if cur && partVerse == v.num {
                // иврит: текст идёт справа налево, а панель действий остаётся как в остальных переводах (не зеркалится)
                partBar(v).frame(maxWidth: .infinity)
                    .environment(\.layoutDirection, .leftToRight)
                    .transition(menuTransition)
            } else if cur && v.num == selected.max() {
                selectionBar(d.verses).frame(maxWidth: .infinity)
                    .environment(\.layoutDirection, .leftToRight)
                    .transition(menuTransition)
            }
        }
        .id(rowID(c, v.num))
    }

    // MARK: - Сплошной текст книги

    /// Вся книга одной лентой: при чтении прокруткой в одной панели (перевод по сети приходит по главам — у него глава)
    private var bookOn: Bool {
        readingStyle != "pages" && !module.online
    }

    /// Несколько панелей: вместо всей книги — окно глав, построенных сразу (см. winStart)
    private var windowMode: Bool { bookOn && panes.panes.count > 1 }
    private var winFirst: Int { winStart > 0 ? winStart : chapter }
    private var chapterTotal: Int { module.books.first { $0.id == book }?.chapters ?? chapter }

    private func syncWindowFlag() {
        if windowMode { panes.scrollSync.windowPanes.insert(pane.id) } else { panes.scrollSync.windowPanes.remove(pane.id) }
    }

    /// Строки глав: для окна глав нужные тексты строятся сразу и записываются для синхронной прокрутки
    private var rowViews: VerseViews? { windowMode ? panes.scrollSync.views(pane.id) : nil }

    @ViewBuilder private var bookList: some View {
        if windowMode {
            VStack(alignment: .leading, spacing: fontSize * verseSpacing) {
                windowTop.id(-1)
                ForEach(bookRows()) { r in bookRow(r) }
                windowBottom.id(-2)
            }
            .scrollTargetLayout()
        } else {
            LazyVStack(alignment: .leading, spacing: fontSize * verseSpacing) {
                bookEdge(-1).id(-1)
                ForEach(bookRows()) { r in bookRow(r) }
                bookEdge(1).id(-2)
            }
            .scrollTargetLayout()
        }
    }

    /// Вверху окна: предыдущая глава (кнопкой), у первой главы — предыдущая книга
    @ViewBuilder private var windowTop: some View {
        if winFirst > 1 {
            chapterEdge(-1)
        } else {
            bookEdge(-1)
        }
    }

    /// Внизу окна: пока есть главы — невидимая «приманка» достраивает следующую; дальше предела — кнопка; конец книги —
    /// переход к следующей книге
    @ViewBuilder private var windowBottom: some View {
        if winFirst + winTail < chapterTotal {
            if winTail < 20 {
                Color.clear.frame(height: 700)
                    .onScrollVisibilityChange { visible in
                        if visible, winTail < 20 { winTail += 1 }
                    }
            } else {
                chapterEdge(1)
            }
        } else {
            bookEdge(1)
        }
    }

    /// Кнопка соседней главы (вверху окна — предыдущая; внизу при очень длинном чтении — следующая)
    @ViewBuilder private func chapterEdge(_ dir: Int) -> some View {
        let c = dir < 0 ? winFirst - 1 : winFirst + winTail + 1
        let short = module.books.first { $0.id == book }?.short.replacingOccurrences(of: ".", with: "") ?? book
        Button {
            panes.go(pane.id, book, c, dir < 0 ? 9999 : 0)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: dir < 0 ? "arrow.up" : "arrow.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(pal.accent)
                    .frame(width: 34, height: 34)
                    .background(pal.accent.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(dir < 0 ? "Предыдущая глава" : "Следующая глава")
                        .font(.footnote)
                        .foregroundStyle(pal.muted)
                    Text(verbatim: "\(short) \(c)")
                        .font(.headline)
                        .foregroundStyle(pal.text)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 10)
            .padding(.trailing, 22)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Capsule())
            .glassEffect(.regular.interactive(), in: Capsule())
        }
        .buttonStyle(.plain)
        .padding(.top, dir > 0 ? fontSize : 0)
        .padding(.bottom, dir < 0 ? fontSize * 0.6 : 24)
    }

    /// Строки всей книги (номера стихов — одним запросом; текст глав строится, когда до них доходит прокрутка)
    private func bookRows() -> [BookRow] {
        let blocksMode = continuous && !module.interlinear
        let key = "\(module.id)|\(book)|\(blocksMode)|\(store.installed.count)|\(windowMode ? "\(winFirst)-\(winTail)" : "")"
        if bookBox.key == key { return bookBox.rows }
        let lay = store.bookLayout(module: module.id, book: book)
        var rows: [BookRow] = []
        let chs = lay.verses.keys.sorted().filter { !windowMode || ($0 >= winFirst && $0 <= winFirst + winTail) }
        var counts: [Int: Int] = [:]
        for c in chs {
            let vs = (lay.verses[c] ?? []).filter { $0 >= 1 && $0 < 999 }
            guard !vs.isEmpty else { continue }
            counts[c] = vs.count
            rows.append(BookRow(id: c * 1000, chapter: c, verse: 0, kind: .title))
            if blocksMode {
                // блоки сплошного текста: новый блок — с заголовка раздела (как blocks())
                let hd = lay.headed[c] ?? []
                for (i, n) in vs.enumerated() where i == 0 || hd.contains(n) {
                    rows.append(BookRow(id: c * 1000 + n, chapter: c, verse: n, kind: .verse))
                }
            } else {
                for n in vs { rows.append(BookRow(id: c * 1000 + n, chapter: c, verse: n, kind: .verse)) }
            }
            rows.append(BookRow(id: c * 1000 + 999, chapter: c, verse: 999, kind: .end))
        }
        bookBox.key = key
        bookBox.rows = rows
        bookBox.chapters = counts.keys.sorted()
        bookBox.counts = counts
        return rows
    }

    @ViewBuilder private func bookRow(_ r: BookRow) -> some View {
        switch r.kind {
        case .title:
            chapterTitleFor(book, r.chapter)
                .padding(.top, r.chapter == bookBox.chapters.first ? 0 : fontSize * 0.6)
                .id(r.id)
        case .end:
            // конец главы на экране и прошло достаточно времени — глава прочитана (история, планы)
            Color.clear.frame(height: max(1, fontSize * 0.4))
                .onScrollVisibilityChange { visible in
                    if visible {
                        startReading(r.chapter, count: bookBox.counts[r.chapter] ?? 0)
                    } else if nav.readingChapter == r.chapter {
                        nav.readTask?.cancel()
                    }
                }
                .id(r.id)
        case .verse:
            let d = chapterCache(r.chapter)
            if continuous && !module.interlinear {
                if let blk = blocks(d.verses, d.heads).first(where: { $0.id == r.verse }) {
                    blockRow(r.chapter, blk, d, views: rowViews)
                } else {
                    Color.clear.frame(height: 1).id(r.id)
                }
            } else if let v = d.verses.first(where: { $0.num == r.verse }) {
                verseRow(r.chapter, v, d, views: rowViews)
            } else {
                Color.clear.frame(height: 1).id(r.id)
            }
        }
    }

    /// Вверху книги — переход к предыдущей книге, внизу — к следующей
    @ViewBuilder private func bookEdge(_ dir: Int) -> some View {
        if let bi = module.books.firstIndex(where: { $0.id == book }), bi + dir >= 0, bi + dir < module.books.count {
            let b = module.books[bi + dir]
            Button {
                panes.go(pane.id, b.id, 1, 0)
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: dir < 0 ? "arrow.up" : "arrow.down")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(pal.accent)
                        .frame(width: 34, height: 34)
                        .background(pal.accent.opacity(0.12), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text(dir < 0 ? "Предыдущая книга" : "Следующая книга")
                            .font(.footnote)
                            .foregroundStyle(pal.muted)
                        Text(b.name)
                            .font(.headline)
                            .foregroundStyle(pal.text)
                    }
                    Spacer(minLength: 0)
                }
                // плашка полностью скруглённая: кружок со стрелкой стоит у края на равном отступе со всех сторон
                .padding(.leading, 10)
                .padding(.trailing, 22)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Capsule())
                .glassEffect(.regular.interactive(), in: Capsule())
            }
            .buttonStyle(.plain)
            .padding(.top, dir > 0 ? fontSize : 0)
            .padding(.bottom, dir < 0 ? fontSize * 0.6 : 24)
        } else {
            Color.clear.frame(height: 1)
        }
    }

    /// Текущая глава панели прямо сейчас (замыкания строк могут быть собраны до того, как она сменилась)
    private var paneChapter: Int {
        panes.panes.first { $0.id == pane.id }?.chapter ?? chapter
    }

    /// Остановились: глава верхнего стиха на экране становится текущей — без прокрутки (текст уже на месте)
    private func settleChapter() {
        guard selected.isEmpty, partVerse == nil else { return }
        guard let top = idsBox.ids.filter({ $0 > 0 && $0 % 1000 != 0 && $0 % 1000 != 999 }).min() else { return }
        let c = top / 1000
        guard c != paneChapter else { return }
        makeCurrent(c, top % 1000)
    }

    private func makeCurrent(_ c: Int, _ v: Int) {
        nav.silent = true
        panes.settle(pane.id, book, c, v)
    }

    /// Нажатие в главе c: в текущей — сразу; в другой — она становится текущей, и нажатие выполняется уже в ней
    private func act(_ c: Int, _ p: PendingTap) {
        guard TapGate.open else { return }
        if c == paneChapter {
            run(p)
            return
        }
        nav.pending = p
        switch p {
        case .tap(_, let n), .double(let n), .long(let n):
            panes.markActive(pane.id) // нажали в этом окне — главу выбирает оно
            makeCurrent(c, n)
        }
    }

    private func run(_ p: PendingTap) {
        switch p {
        case .tap(let url, let v): tapped(url, v)
        case .double(let v): doubleTapped(chapterData().verses.first { $0.num == v })
        case .long(let v): longPressed(v)
        }
    }

    /// Глава, её заголовки, числа параллельных мест и иллюстраций и готовый текст стихов — собираются один раз и
    /// пересобираются только при смене перевода, оформления или отметок этой главы (выделение стиха их не трогает)
    private func chapterCache(_ c: Int) -> ChapterCache {
        let favs = favNums(c)
        let comm = expandedComm.filter { $0.hasPrefix("\(c)|") }.sorted()
        let key = "\(favs.sorted())|\(partKey(c))|\(marks.wordMarksSignature(book, c))|\(colorScheme == .dark)|\(module.id)|\(book)|\(c)|\(fontSize)|\(lineHeight)|\(fontFamily)|\(fontWeight)|\(showNumbers)|\(showStrongs)|\(verseNumPos)|\(showXrefs)|\(showIllus)|\(theme)|\(store.installed.count)|\(inlineRaw)|\(commentView)|\(commentaryFontSize)|\(comm)|\(onlineTick)|\(continuous)|\(continuousComments)|\(c == chapter && !flashWords.isEmpty ? "\(flashVerse):\(flashWords):\(flashWhole):\(flashStage)" : "")"
        if let x = cacheBox.chapters[c], x.key == key { return x }
        let verses = store.verses(module: module.id, book: book, chapter: c)
        let heads = store.headings(module: module.id, book: book, chapter: c)
        let xcounts = showXrefs ? store.xrefCounts(module: module.id, book: book, chapter: c) : [:]
        let icounts = showIllus ? store.illustrationCounts(book: book, chapter: c) : [:]
        var attr: [Int: NSAttributedString] = [:]
        for v in verses {
            attr[v.num] = attributedNS(v, c, xrefs: xcounts[v.num] ?? 0, illus: icounts[v.num] ?? 0, number: true, numberLink: true)
        }
        let x = ChapterCache(key: key, verses: verses, heads: heads, xcounts: xcounts, icounts: icounts, attr: attr)
        // держим главы рядом с этой (на экране — одна-две), далёкие отпускаем
        if cacheBox.chapters.count > 10 {
            cacheBox.chapters = cacheBox.chapters.filter { abs($0.key - c) <= 3 || $0.key == chapter }
        }
        cacheBox.chapters[c] = x
        return x
    }

    /// Текущая глава
    private func chapterData() -> ChapterCache { chapterCache(chapter) }

    /// Номер стиха, к которому относится ссылка в тексте
    private func verseOf(_ url: URL) -> Int? {
        let s = url.absoluteString
        switch url.scheme {
        case "aobword": return s.dropFirst("aobword:".count).split(separator: ",").first.flatMap { Int($0) }
        case "aobstrong": return s.split(separator: "@").last.flatMap { Int($0) }
        case "aobxref": return Int(s.dropFirst("aobxref:".count))
        case "aobillus": return Int(s.dropFirst("aobillus:".count))
        case "aobcomm": return s.dropFirst("aobcomm:".count).split(separator: ",").first.flatMap { Int($0) }
        case "aobcommx": return s.dropFirst("aobcommx:".count).split(separator: ",").first.flatMap { Int($0) }
        case "aobverse": return Int(s.dropFirst("aobverse:".count))
        default: return nil
        }
    }

    private func startReading(_ c: Int, count: Int) {
        nav.readTask?.cancel()
        guard count > 0 else { return }
        let b = book
        nav.readingChapter = c
        nav.readTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(PlanLogic.minSeconds(count) * 1_000_000_000))
            if Task.isCancelled { return }
            let r = plans.chapterRead(book: b, chapter: c)
            if let f = r.finished.first {
                show("План «\(f)»: на сегодня всё ✓")
            } else if let p = r.credited.first {
                show("Засчитано в план «\(p)»")
            }
        }
    }

    /// Подсветить стих, к которому перешли, и найденные слова, если пришли из поиска (слова — пять секунд, стих — три)
    private func flash() {
        let v = focus
        guard v > 0 && v < 9999 else { return }
        var words = ""
        var whole = false
        if let j = panes.lastJump, j.id == pane.id, Date().timeIntervalSince(j.at) < 3 {
            words = j.words ?? ""
            whole = j.whole
            panes.lastJump = nil
        }
        flashWhole = whole
        flashWords = words
        flashStage = 0
        flashVerse = 0
        flashVerse = v
        // стих и найденные слова — две секунды, потом плавно гаснут за 0,2 с. Новый переход (в том числе на тот же
        // стих) начинает отсчёт заново — старый таймер его не гасит
        flashToken += 1
        let token = flashToken
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard flashToken == token else { return }
            // плашки слов бледнеют ступенями, фон стиха — анимацией 0,2 с
            if !flashWords.isEmpty {
                for stage in 1...2 {
                    flashStage = stage
                    try? await Task.sleep(nanoseconds: 67_000_000)
                    guard flashToken == token else { return }
                }
            }
            flashVerse = 0
            flashWords = ""
            flashStage = 0
        }
    }

    /// Повторный переход на то же место (ссылка, закладка, поиск): снова прокрутить и подсветить
    private func repeatJump(_ seq: Int, proxy: ScrollViewProxy) {
        DispatchQueue.main.async {
            guard seq != handledJump, let j = panes.lastJump, j.id == pane.id else { return }
            handledJump = seq
            scroll(proxy, initial: false, animated: true)
            flash()
        }
    }

    private func show(_ s: String) {
        toast = s
        Task {
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if toast == s { toast = nil }
        }
    }

    /// К месту панели. initial — экран только появился (открыли книгу, сменили перевод): встаём сразу, без «подъезда»,
    /// и там, где читали (верхний видимый стих), если глава та же
    /// Куда ставить стих при переходе: не вплотную к верхнему меню, а на ~10 пт ниже. Точка привязки задаётся долей
    /// высоты окна (одной и той же для стиха и для окна), поэтому доля считается из высоты окна и типичной высоты стиха
    private var jumpAnchor: UnitPoint {
        UnitPoint(x: 0.5, y: min(0.05, 10 / max(200, paneHeight - 90)))
    }

    private func scroll(_ proxy: ScrollViewProxy, initial: Bool, animated: Bool = true) {
        var v = focus
        if initial, (panes.live.chapter[pane.id] ?? chapter) == chapter, let lv = panes.live.verse[pane.id], lv > 0 { v = lv }
        var t = Transaction()
        t.disablesAnimations = true
        if bookOn {
            let rows = bookBox.rows.filter { $0.chapter == chapter && $0.kind == .verse }
            // стих 0/1 — заголовок главы; 9999 — конец главы; иначе строка стиха (в сплошном тексте — его блок)
            var target = rows.isEmpty ? (bookBox.rows.first?.id ?? -1) : chapter * 1000
            if v >= 9999 {
                target = rows.last?.id ?? target
            } else if v > 1, let r = rows.last(where: { $0.verse <= v }) {
                target = r.id
            }
            if initial {
                withTransaction(t) { proxy.scrollTo(target, anchor: jumpAnchor) }
                // второй раз — после раскладки: строки выше нужной ещё не были построены, их высота была примерной
                DispatchQueue.main.async {
                    withTransaction(t) { proxy.scrollTo(target, anchor: jumpAnchor) }
                    positioned = true
                }
            } else if animated {
                withAnimation { proxy.scrollTo(target, anchor: jumpAnchor) }
            } else {
                // другая глава книги: сразу, без «проезда» через всю книгу
                withTransaction(t) { proxy.scrollTo(target, anchor: jumpAnchor) }
                DispatchQueue.main.async { withTransaction(t) { proxy.scrollTo(target, anchor: jumpAnchor) } }
            }
            return
        }
        guard v > 0 else { return }
        var target = v == 1 ? 0 : v
        let d = chapterData()
        if continuous, let blk = blocks(d.verses, d.heads).first(where: { $0.verses.contains { $0.num == v } }) {
            target = blk.id
        }
        if initial && v != focus {
            // открыли или закрыли панель — глава построилась заново: остаёмся на том же стихе
            DispatchQueue.main.async { withTransaction(t) { proxy.scrollTo(target, anchor: jumpAnchor) } }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            withAnimation { proxy.scrollTo(target, anchor: jumpAnchor) }
        }
    }

    /// На сколько текст вытянут вверх за конец главы (0 — не вытянут): смещение прокрутки сверх наибольшего
    private func bottomOver(fallback: CGFloat) -> CGFloat {
        guard let sv = panes.scrollSync.scrollView(pane.id), sv.window != nil else { return fallback }
        let maxY = max(-sv.adjustedContentInset.top, sv.contentSize.height + sv.adjustedContentInset.bottom - sv.bounds.height)
        return sv.contentOffset.y - maxY
    }

    /// Сколько прочитано книги: главы до этой плюс доля этой главы
    private func updateProgress(_ c: Int, _ verse: Int, _ count: Int) {
        let chapters = Double(max(1, module.books.first { $0.id == book }?.chapters ?? 1))
        let inChapter = Double(max(0, verse - 1)) / Double(max(1, count))
        let v = (Double(c - 1) + inChapter) / chapters
        // полоску оповещаем, только когда она заметно сдвинулась
        if abs((panes.live.progress[pane.id] ?? -1) - v) > 0.001 { panes.live.progress[pane.id] = v }
    }

    /// Соседняя глава (или книга, если эта глава крайняя) — что откроется, если потянуть за край
    private func neighbour(_ delta: Int) -> (kind: String, name: String)? {
        guard let bi = module.books.firstIndex(where: { $0.id == book }) else { return nil }
        let b = module.books[bi]
        let short = b.short.replacingOccurrences(of: ".", with: "")
        if delta > 0 {
            if chapter < b.chapters { return ("Следующая глава", "\(short) \(chapter + 1)") }
            if bi + 1 < module.books.count { return ("Следующая книга", module.books[bi + 1].name) }
        } else {
            if chapter > 1 { return ("Предыдущая глава", "\(short) \(chapter - 1)") }
            if bi > 0 { return ("Предыдущая книга", module.books[bi - 1].name) }
        }
        return nil
    }

    /// Прокрутка вниз прячет шапку, вверх — возвращает; у самого верха и при выделении — на месте
    /// Место под шапкой панели: при нескольких панелях шапка компактная
    private var headerTop: CGFloat {
        panes.panes.count > 1 ? PaneView.compactHeaderHeight : PaneView.headerHeight
    }

    private func trackChrome(_ y: CGFloat) {
        // запоминается в ящике, а не в @State: запись на каждом кадре прокрутки иначе перестраивала бы весь текст
        let d = y - nav.chromeLastY
        nav.chromeLastY = y
        // переходы к стиху, возврат на сохранённое место, прокрутка, поставленная синхронизацией, — не повод прятать меню
        guard touchScroll.user else { return }
        // несколько окон: какое бы окно ни листали, уходит нижнее меню (оно следует за первым окном), шапки стоят
        let target = panes.panes.count > 1 ? (panes.panes.first?.id ?? pane.id) : pane.id
        func set(_ h: Bool) {
            if (panes.chrome.hidden[target] ?? false) != h { withAnimation(.easeInOut(duration: 0.2)) { panes.chrome.hidden[target] = h } }
        }
        guard hideOnScroll, selected.isEmpty, partVerse == nil, y > 80 else {
            nav.chromeAcc = 0
            set(false)
            return
        }
        if d == 0 || abs(d) > 1500 { return }
        nav.chromeAcc = (nav.chromeAcc > 0) == (d > 0) ? nav.chromeAcc + d : d
        if nav.chromeAcc > 14 {
            nav.chromeAcc = 0
            set(true)
        } else if nav.chromeAcc < -10 {
            nav.chromeAcc = 0
            set(false)
        }
    }

    private func toggle(_ n: Int) {
        if selected.contains(n) { selected.remove(n) } else { selected.insert(n) }
    }

    private func partKey(_ c: Int) -> String {
        let fp = marks.data.favorites.filter { $0.book == book && $0.chapter == c }.compactMap { f in f.part.map { "\(f.verse):\($0.from)-\($0.to)" } }
        // пока часть стиха не выбрана — ключ пуст: иначе при каждой смене главы перестраивались бы обе (старая и новая)
        let sel = (c == chapter && partVerse != nil) ? "\(partVerse ?? 0):\(partFrom ?? -1):\(partTo ?? -1)" : ""
        return "\(sel)|\(fp.sorted())"
    }

    private func partRange(_ n: Int) -> ClosedRange<Int>? {
        guard partVerse == n, let a = partFrom else { return nil }
        let b = partTo ?? a
        return min(a, b)...max(a, b)
    }

    private func favPartRange(_ c: Int, _ n: Int) -> ClosedRange<Int>? {
        guard let p = marks.data.favorites.first(where: { $0.book == book && $0.chapter == c && $0.verse == n })?.part else { return nil }
        return min(p.from, p.to)...max(p.from, p.to)
    }

    /// Любимые стихи главы (сердечко ставится в текст между номером и словами)
    private func favNums(_ c: Int) -> Set<Int> {
        Set(marks.data.favorites.filter { $0.book == book && $0.chapter == c }.map { $0.verse })
    }

    private func background(_ ch: Int, _ n: Int) -> Color {
        let cur = ch == chapter
        if cur && selected.contains(n) { return pal.accent.opacity(0.16) }
        // звучащий стих подсвечен — во всех окнах, не только в переводе, который озвучен (нумерация у них одна)
        if audio.active, let c = audio.current, c.book == book, c.chapter == ch, c.verse == n {
            return pal.accent.opacity(0.16)
        }
        if let c = hlColor(marks.highlight(MarksStore.key(book, ch, n))) {
            return c.color.opacity(0.4)
        }
        // любимый стих — сплошной розовый цвет, без вспышки и затухания
        if marks.isFavorite(MarksStore.key(book, ch, n)) { return Color(hex: 0xd9475e).opacity(0.2) }
        if cur && n == flashVerse { return pal.hl }
        return Color.clear
    }

    private static let wordRe = try! NSRegularExpression(pattern: "[\\p{L}\\p{M}]+(?:[-’'][\\p{L}\\p{M}]+)*")

    private var readerFont: Font {
        ReadingFonts.font(fontFamily, size: fontSize, weight: fontWeight)
    }

    private func headingText(_ h: String) -> some View {
        ReaderStyle.heading(h, family: fontFamily, size: fontSize, weight: fontWeight, scale: headingSize, color: HeadingStyle.color(headingColor, pal))
    }

    private struct VerseBlock: Identifiable {
        let id: Int
        let heading: String?
        let verses: [Verse]
    }

    /// Стихи сплошным текстом: новый блок начинается с заголовка раздела
    private func blocks(_ verses: [Verse], _ heads: [Int: String]) -> [VerseBlock] {
        var out: [VerseBlock] = []
        var cur: [Verse] = []
        var head: String? = nil
        for v in verses {
            if let h = heads[v.num], !cur.isEmpty {
                out.append(VerseBlock(id: cur[0].num, heading: head, verses: cur))
                cur = []
                head = h
            } else if let h = heads[v.num] {
                head = h
            }
            cur.append(v)
        }
        if !cur.isEmpty { out.append(VerseBlock(id: cur[0].num, heading: head, verses: cur)) }
        return out
    }

    private func uiFont(_ size: CGFloat, _ weight: Double? = nil) -> UIFont {
        ReadingFonts.uiFont(fontFamily, size: size, weight: weight ?? fontWeight)
    }

    private func paragraph() -> NSParagraphStyle {
        ReaderStyle.paragraph(fontSize, lineHeight, rtl: Bidi.isRTLLang(module.language))
    }

    private func continuousNS(_ c: Int, _ blk: VerseBlock, _ xcounts: [Int: Int], _ icounts: [Int: Int]) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for v in blk.verses {
            let part = NSMutableAttributedString(attributedString: attributedNS(v, c, xrefs: xcounts[v.num] ?? 0, illus: icounts[v.num] ?? 0, number: true, numberLink: true))
            if let bgc = continuousBackground(c, v.num) {
                part.addAttribute(.aobPlate, value: PlateStyle(UIColor(bgc), radius: 8, inflate: 3), range: NSRange(location: 0, length: part.length))
            }
            out.append(part)
            out.append(NSAttributedString(string: " ", attributes: [.font: uiFont(fontSize), .aobVerse: v.num, .paragraphStyle: paragraph()]))
        }
        return out
    }

    private func continuousBackground(_ ch: Int, _ n: Int) -> Color? {
        let c = background(ch, n)
        return c == Color.clear ? nil : c
    }

    /// Текст стиха для UIKit: слова, номера Стронга, метки — с ссылками (aobURL) и номером стиха (aobVerse)
    private func attributedNS(_ v: Verse, _ ch: Int, xrefs: Int, illus: Int, number: Bool, numberLink: Bool) -> NSAttributedString {
        typealias K = NSAttributedString.Key
        let out = NSMutableAttributedString()
        let base = uiFont(fontSize)
        let ink = UIColor(pal.text)
        func add(_ s: String, _ attrs: [K: Any] = [:]) {
            var a: [K: Any] = [.font: base, .foregroundColor: ink, .aobVerse: v.num, .aobChapter: ch]
            a.merge(attrs) { _, new in new }
            out.append(NSAttributedString(string: s, attributes: a))
        }
        if showNumbers && number {
            var a: [K: Any] = [.font: ReaderStyle.numberFont(fontSize), .foregroundColor: UIColor(pal.verseNum)]
            if verseNumPos == "sup" { a[.baselineOffset] = ReaderStyle.supOffset(fontSize) }
            if numberLink { a[.aobURL] = URL(string: "aobverse:\(v.num)")! }
            add("\(v.num) ", a)
        }
        if favNums(ch).contains(v.num) {
            add("♥ ", [.font: UIFont.systemFont(ofSize: fontSize * 0.62), .foregroundColor: UIColor(Color(hex: 0xd9475e))])
        }
        var wi = 0
        // слова, выделенные из подстрочника (цветом или жирным): считаем одинаковые слова стиха по порядку
        let wmarks = marks.wordTextMarks(book, ch, v.num)
        // и по номерам Стронга (в RST+ слово перевода может отличаться от подстрочника: «Увидевший» — «Увидев»)
        let smarks = marks.wordStrongMarks(book, ch, v.num)
        let tokens = Markup.parse(v.text)
        let skeys = smarks.isEmpty ? [] : WordKey.strongKeys(tokens.map(\.strongs))
        var wocc: [String: Int] = [:]
        // выделенные слова — плашкой, как выделенная часть стиха: соседние слова одного цвета сливаются в одну плашку
        var wSpans: [(Int, Int, UIColor)] = []
        func wordColor(_ keys: [String], strong: [String] = []) -> UIColor? {
            guard let st = keys.compactMap({ wmarks[$0] }).first ?? strong.compactMap({ smarks[$0] }).first, let hl = hlColor(st) else { return nil }
            // тёмная ли страница — по теме чтения («Как в системе» — по телефону): на светлой «Сепии» при тёмном
            // телефоне плашка была бы бледной
            return UIColor(hl.wordFill(dark: theme == "system" ? colorScheme == .dark : pal.dark))
        }
        func noteWord(_ from: Int, _ to: Int, _ c: UIColor) {
            if let l = wSpans.last, l.2 == c, from - l.1 <= 1 { wSpans[wSpans.count - 1].1 = to } else { wSpans.append((from, to, c)) }
        }
        let sel = ch == chapter ? partRange(v.num) : nil
        let fav = favPartRange(ch, v.num)
        // выделенная часть стиха и любимая часть — не подсветка каждого слова, а одна цельная плашка от начала
        // первого слова до конца последнего (вместе с пробелами), её рисует PlateLayoutManager — как во Flutter
        var selSpan: (Int, Int)?
        var favSpan: (Int, Int)?
        func track(_ i: Int, _ a: Int, _ b: Int) {
            if let r = sel, r.contains(i) { selSpan = (selSpan?.0 ?? a, b) }
            if let r = fav, r.contains(i) { favSpan = (favSpan?.0 ?? a, b) }
        }
        for (ti, t) in tokens.enumerated() {
            let slant: [K: Any] = t.italic ? [.obliqueness: 0.2] : [:]
            if !t.strongs.isEmpty {
                // слово с номером Стронга — целиком одна ссылка на окно слова
                var a = slant
                a[.aobURL] = URL(string: "aobword:\(v.num),\(ti),-1")!
                let wc = wmarks.isEmpty && smarks.isEmpty ? nil : wordColor(WordKey.keys(t.text, occ: &wocc), strong: ti < skeys.count ? skeys[ti] : [])
                let at = out.length
                add(t.text, a)
                if let wc { noteWord(at, out.length, wc) }
                track(wi, at, out.length)
                wi += 1
                if showStrongs {
                    // номера Стронга — ссылки: нажатие открывает словарную статью
                    for key in t.strongs {
                        add(" " + key, [.font: UIFont.systemFont(ofSize: fontSize * 0.55), .baselineOffset: fontSize * 0.3, .foregroundColor: UIColor(pal.accent), .aobURL: URL(string: "aobstrong:\(key)@\(v.num)")!])
                    }
                }
            } else {
                // обычный текст: каждое слово — ссылка, знаки между словами — просто текст
                let ns = t.text as NSString
                var pos = 0
                var k = 0
                for m in Self.wordRe.matches(in: t.text, range: NSRange(location: 0, length: ns.length)) {
                    if m.range.location > pos {
                        add(ns.substring(with: NSRange(location: pos, length: m.range.location - pos)), slant)
                    }
                    var a = slant
                    a[.aobURL] = URL(string: "aobword:\(v.num),\(ti),\(k)")!
                    let wc = wmarks.isEmpty ? nil : wordColor(WordKey.keys(ns.substring(with: m.range), occ: &wocc))
                    let at = out.length
                    add(ns.substring(with: m.range), a)
                    if let wc { noteWord(at, out.length, wc) }
                    track(wi, at, out.length)
                    wi += 1
                    k += 1
                    pos = m.range.location + m.range.length
                }
                if pos < ns.length { add(ns.substring(from: pos), slant) }
            }
        }
        for w in wSpans where w.1 > w.0 {
            out.addAttribute(.aobPlate, value: PlateStyle(w.2, radius: 6, inflate: 2), range: NSRange(location: w.0, length: w.1 - w.0))
        }
        if let f = favSpan, f.1 > f.0 {
            out.addAttribute(.aobPlate, value: PlateStyle(UIColor(Color(hex: 0xd9475e).opacity(0.2)), radius: 6, inflate: 2), range: NSRange(location: f.0, length: f.1 - f.0))
        }
        if let f = selSpan, f.1 > f.0 {
            out.addAttribute(.aobPlate, value: PlateStyle(UIColor(pal.accent.opacity(0.24)), radius: 6, inflate: 2), range: NSRange(location: f.0, length: f.1 - f.0))
        }
        if xrefs > 0 {
            // число параллельных мест после стиха: нажатие открывает их список
            add(ReaderStyle.xrefText(xrefs), [.font: ReaderStyle.markFont(fontSize), .foregroundColor: UIColor(pal.accent), .aobURL: URL(string: "aobxref:\(v.num)")!])
        }
        if illus > 0 {
            // иллюстрации к стиху: значок «фото» без числа (как в вебе), цвета акцента — как у параллельных мест; нажатие открывает их
            let url = URL(string: "aobillus:\(v.num)")!
            let small = UIFont.systemFont(ofSize: fontSize * 0.62, weight: .medium)
            add(" ", [.font: small, .aobURL: url])
            let cfg = UIImage.SymbolConfiguration(pointSize: fontSize * 0.6, weight: .semibold)
            if let img = UIImage(systemName: "photo", withConfiguration: cfg)?.withTintColor(UIColor(pal.accent), renderingMode: .alwaysOriginal) {
                let att = NSTextAttachment(image: img)
                att.bounds = CGRect(x: 0, y: (small.capHeight - img.size.height) / 2, width: img.size.width, height: img.size.height)
                let a = NSMutableAttributedString(attachment: att)
                a.addAttributes([.aobURL: url, .aobVerse: v.num], range: NSRange(location: 0, length: a.length))
                out.append(a)
            }
        }
        if continuous && continuousComments && !module.interlinear {
            // сплошной текст: толкования к стиху — значком «книга» с числом, как параллельные места; нажатие открывает их
            let n = inlineComments(v.num, ch).count
            if n > 0 {
                let url = URL(string: "aobcomm:\(v.num)")!
                let small = UIFont.systemFont(ofSize: fontSize * 0.62, weight: .medium)
                add(" ", [.font: small, .aobURL: url])
                let cfg = UIImage.SymbolConfiguration(pointSize: fontSize * 0.6, weight: .semibold)
                if let img = UIImage(systemName: "text.book.closed", withConfiguration: cfg)?.withTintColor(UIColor(pal.accent), renderingMode: .alwaysOriginal) {
                    let att = NSTextAttachment(image: img)
                    att.bounds = CGRect(x: 0, y: (small.capHeight - img.size.height) / 2, width: img.size.width, height: img.size.height)
                    let a = NSMutableAttributedString(attachment: att)
                    a.addAttributes([.aobURL: url, .aobVerse: v.num], range: NSRange(location: 0, length: a.length))
                    out.append(a)
                }
                add("\u{2009}\(n)", [.font: small, .foregroundColor: UIColor(pal.accent), .aobURL: url])
            }
        }
        let mainLength = out.length
        // пришли из поиска: найденные слова в этом стихе — плашками цвета акцента (на пять секунд)
        if ch == chapter, v.num == flashVerse, !flashWords.isEmpty, let re = SearchEngine.regex(for: flashWords, wholeWord: flashWhole) {
            let plate = PlateStyle(UIColor(pal.accent.opacity(0.32 * (flashStage == 0 ? 1 : (flashStage == 1 ? 0.62 : 0.3)))), radius: 5, inflate: 2)
            for m in re.matches(in: out.string, range: NSRange(location: 0, length: mainLength)) where m.range.length > 0 {
                out.addAttribute(.aobPlate, value: plate, range: m.range)
            }
        }
        out.addAttribute(.paragraphStyle, value: paragraph(), range: NSRange(location: 0, length: mainLength))
        if !continuous { appendComments(out, v, ch) }
        return out
    }

    /// Перевод по сети: главы ещё нет — загрузить и показать
    private func loadOnline() async {
        guard module.online, !store.hasChapter(module.id, book, chapter) else { return }
        onlineErr = nil
        do {
            try await store.loadOnlineChapter(module.id, book, chapter)
            onlineTick += 1
        } catch let e as OnlineError {
            if Task.isCancelled { return }
            onlineErr = e.message
        } catch {
            if Task.isCancelled { return } // быстро листаем: прежняя загрузка отменена — это не «нет сети»
            onlineErr = OnlineError.net.message
        }
    }

    /// Включённые для текста комментарии: не выбрано ничего — все установленные
    private func inlineModules() -> [InstalledModule] {
        let all = store.commentaries
        if inlineRaw.isEmpty { return all }
        let ids = (try? JSONDecoder().decode([String].self, from: Data(inlineRaw.utf8))) ?? []
        return all.filter { ids.contains($0.id) }
    }

    private func inlineComments(_ verse: Int, _ c: Int) -> [(module: InstalledModule, text: String)] {
        let mods = inlineModules()
        if mods.isEmpty { return [] }
        let key = "\(book)|\(c)|\(mods.map { $0.id })"
        if commBox.maps[key] == nil {
            if commBox.maps.count > 8 { commBox.maps = [:] }
            commBox.maps[key] = store.commentaryChapter(book: book, chapter: c, modules: mods)
        }
        var order: [String] = []
        var by: [String: (InstalledModule, [String])] = [:]
        for it in commBox.maps[key]?[verse] ?? [] {
            let t = (it.title.isEmpty ? "" : it.title + ". ") + it.text
            if by[it.module.id] == nil { order.append(it.module.id); by[it.module.id] = (it.module, []) }
            by[it.module.id]?.1.append(t)
        }
        return order.compactMap { id in by[id].map { (module: $0.0, text: $0.1.joined(separator: " ")) } }
    }

    /// Комментарии после стиха: текстом под стихом (свёрнут, нажатие раскрывает) или меткой «💬 Название»
    private func appendComments(_ out: NSMutableAttributedString, _ v: Verse, _ ch: Int) {
        let items = inlineComments(v.num, ch)
        if items.isEmpty { return }
        let accent = UIColor(pal.accent)
        if commentView == "tag" {
            // метки после стиха: серое название каждого комментария; нажатие открывает всплывающее окно с его текстом
            for it in items {
                let tag = ReaderStyle.commentTag(it.module.tagName, size: fontSize, gapFont: uiFont(fontSize * 0.7), muted: UIColor(pal.muted))
                tag.addAttribute(.aobVerse, value: v.num, range: NSRange(location: 0, length: tag.length))
                tag.addAttribute(.aobURL, value: URL(string: "aobcomm:\(v.num),\(it.module.id)")!, range: NSRange(location: 2, length: tag.length - 2))
                out.append(tag)
            }
            return
        }
        for it in items {
            let key = "\(v.num),\(it.module.id)"
            let open = expandedComm.contains("\(ch)|\(key)")
            let part = ReaderStyle.commentBelow(it.module.tagName, it.text, open: open, commentarySize: commentaryFontSize, lineHeight: lineHeight,
                                                accent: accent, ink: UIColor(pal.text), rtl: Bidi.isRTLLang(module.language))
            part.addAttributes([.aobURL: URL(string: "aobcommx:\(key)")!, .aobVerse: v.num], range: NSRange(location: 0, length: part.length))
            out.append(part)
        }
    }

    // MARK: - Нажатия на текст

    /// Короткое нажатие: на слове, номере Стронга, метке — их действие; на любом другом месте стиха — выделение (если оно уже идёт)
    private func tapped(_ url: URL?, _ verse: Int) {
        if let url {
            openLink(url)
        } else if case .word? = req.sheet {
            // маленькое окно слова открыто, текст под ним живой: нажатие мимо слова закрывает окно
            req.sheet = nil
        } else if !selected.isEmpty {
            toggle(verse)
        }
    }

    /// Двойное касание — любимый стих (без выделения)
    private func doubleTapped(_ v: Verse?) {
        guard let v, selected.isEmpty else { return }
        if Date().timeIntervalSince(req.openedAt) < 0.5 {
            req.sheet = nil
        }
        marks.toggleFavorite(book, chapter, v.num, text: Markup.plain(v.text))
    }

    /// Долгое нажатие в любом месте стиха (и на слове) выделяет его
    private func longPressed(_ verse: Int) {
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        partVerse = nil
        selected.insert(verse)
    }

    private func openLink(_ url: URL) {
        // выбор части стиха: нажатия по словам этого стиха ставят начало и конец
        if let pv = partVerse, url.scheme == "aobword", verseOf(url) == pv {
            if let wi = partWordIndex(url) {
                if partFrom == nil || partTo != nil { partFrom = wi; partTo = nil } else { partTo = wi }
            }
            return
        }
        // идёт выделение стихов: нажатие на слово, номер Стронга и метки только выделяет стих, словарь не открывается
        if !selected.isEmpty, let v = verseOf(url) {
            toggle(v)
            return
        }
        if let k = StrongLinks.key(from: url) {
            req.openedAt = Date()
            // номер Стронга в тексте — сразу статья словаря Стронга на всю высоту
            req.open(.dict(DictRequest(text: k, strongs: [k], morph: [], book: book, chapter: chapter, verse: verseOf(url) ?? focus, autoOpen: true)))
            return
        }
        if url.scheme == "aobxref", let v = Int(url.absoluteString.dropFirst("aobxref:".count)) {
            panel = .xrefs(v)
            return
        }
        if url.scheme == "aobword" {
            openWord(url)
            return
        }
        if url.scheme == "aobillus", let v = Int(url.absoluteString.dropFirst("aobillus:".count)) {
            panel = .illustrations(v)
            return
        }
        if url.scheme == "aobcomm" {
            let p = url.absoluteString.dropFirst("aobcomm:".count).split(separator: ",", maxSplits: 1).map(String.init)
            if let v = p.first.flatMap({ Int($0) }) { panel = p.count > 1 ? .commentaryOf(v, p[1]) : .commentary(v) }
            return
        }
        if url.scheme == "aobcommx" {
            // комментарий под стихом: нажатие раскрывает его целиком и сворачивает обратно
            let k = String(url.absoluteString.dropFirst("aobcommx:".count))
            let ck = "\(chapter)|\(k)"
            if expandedComm.contains(ck) { expandedComm.remove(ck) } else { expandedComm.insert(ck) }
            return
        }
        if url.scheme == "aobverse", let v = Int(url.absoluteString.dropFirst("aobverse:".count)) {
            toggle(v)
        }
    }

    /// Номер слова в стихе: слово с номером Стронга — одно слово, в обычном тексте — каждое слово отдельно
    private func partWordIndex(_ url: URL) -> Int? {
        let p = url.absoluteString.dropFirst("aobword:".count).split(separator: ",").map { Int($0) ?? -1 }
        guard p.count == 3, let raw = store.verseRaw(module: module.id, book: book, chapter: chapter, verse: p[0]) else { return nil }
        let toks = Markup.parse(raw)
        guard p[1] >= 0, p[1] < toks.count else { return nil }
        var n = 0
        for i in 0..<p[1] {
            n += toks[i].strongs.isEmpty ? Self.wordRe.numberOfMatches(in: toks[i].text, range: NSRange(location: 0, length: (toks[i].text as NSString).length)) : 1
        }
        return toks[p[1]].strongs.isEmpty ? n + max(p[2], 0) : n
    }

    private func verseWords(_ num: Int) -> [String] {
        guard let raw = store.verseRaw(module: module.id, book: book, chapter: chapter, verse: num) else { return [] }
        var out: [String] = []
        for t in Markup.parse(raw) {
            if !t.strongs.isEmpty { out.append(t.text); continue }
            let ns = t.text as NSString
            for m in Self.wordRe.matches(in: t.text, range: NSRange(location: 0, length: ns.length)) { out.append(ns.substring(with: m.range)) }
        }
        return out
    }

    private func partText(_ num: Int) -> String {
        guard let r = partRange(num) else { return "" }
        let w = verseWords(num)
        guard r.lowerBound < w.count else { return "" }
        return w[r.lowerBound...min(r.upperBound, w.count - 1)].joined(separator: " ")
    }

    private func endPart() {
        partVerse = nil
        partFrom = nil
        partTo = nil
    }

    /// Выбор части стиха прямо в тексте: нажмите первое и последнее слово — они закрашиваются; действия — под стихом
    private func partBar(_ v: Verse) -> some View {
        let text = partText(v.num)
        let short = Books.info(book)?.short ?? bookName
        let quote = "\"\(text)\" - \(short) \(chapter):\(v.num)"
        return VStack(spacing: 8) {
            if partFrom == nil {
                Text(partTo == nil ? "Нажмите первое и последнее слово части" : "")
                    .font(.footnote).foregroundStyle(pal.muted)
            }
            HStack(spacing: 4) {
                if !text.isEmpty, let r = partRange(v.num) {
                    barButton("heart", "В любимые") {
                        marks.setFavoritePart(book, chapter, v.num, text: text, part: Part(from: r.lowerBound, to: r.upperBound))
                        endPart()
                    }
                    barButton("scroll", "В проповедь") {
                        sermonPick = SermonPick { id in partToSermon(id, v.num, text) }
                    }
                    barButton("doc.on.doc", "Копировать") {
                        UIPasteboard.general.string = quote
                        show("Часть стиха скопирована")
                        endPart()
                    }
                }
                barButton("xmark", "Отмена") { endPart() }
            }
            .padding(.horizontal, 8)
            .glassEffect(.regular, in: Capsule())
        }
        .padding(.bottom, 8)
    }

    private func partToSermon(_ id: String, _ num: Int, _ text: String) {
        sermons.addVerses(to: id, items: [VerseItem(book: book, chapter: chapter, verse: num, text: text, moduleId: module.id, part: true)], moduleId: module.id)
        show("Добавлено в проповедь")
        endPart()
    }

    private func barLabel(_ icon: String, _ title: LocalizedStringKey) -> some View {
        // размеры, как у пунктов нижнего меню: значок 20, подпись 10 — в панель помещается больше кнопок
        VStack(spacing: 2) {
            Image(systemName: icon).font(.system(size: 20)).frame(height: 24)
            Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, minHeight: 50)
    }

    private func barButton(_ icon: String, _ title: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { barLabel(icon, title) }
            .buttonStyle(.plain)
    }

    /// Нажатие на слово: находим слово и его разметку (номера Стронга, морфология) и открываем окно слова
    private func openWord(_ url: URL) {
        // выбор словаря уже на экране: нажатие на слово (то же или другое) только убирает его, а не раскрывает окно
        if case .word = req.sheet {
            req.sheet = nil
            return
        }
        let p = url.absoluteString.dropFirst("aobword:".count).split(separator: ",").map { Int($0) ?? -1 }
        guard p.count == 3, let raw = store.verseRaw(module: module.id, book: book, chapter: chapter, verse: p[0]) else { return }
        let toks = Markup.parse(raw)
        guard p[1] >= 0, p[1] < toks.count else { return }
        let t = toks[p[1]]
        var text = t.text
        if p[2] >= 0 {
            let ns = t.text as NSString
            let ms = Self.wordRe.matches(in: t.text, range: NSRange(location: 0, length: ns.length))
            guard p[2] < ms.count else { return }
            text = ns.substring(with: ms[p[2]].range)
        }
        req.openedAt = Date()
        // номер слова в стихе RST+ — по нему в статье видна форма слова оригинала
        let wi = (!t.strongs.isEmpty && module.id == Align.taggedRu(store)?.id) ? partWordIndex(url) : nil
        // подстрочник: слово оригинала известно сразу, его разбор — из греческого (еврейского) текста стиха
        var ow: OrigInfo?
        if module.interlinear, let o = t.orig, let n = t.strongs.first {
            let key = Align.strongNum(n)
            let occ = toks[..<p[1]].filter { $0.strongs.first.map(Align.strongNum) == key }.count
            ow = OrigInfo(orig: o, morph: t.morph.first ?? Align.origMorph(store: store, book: book, chapter: chapter, verse: p[0], num: n, occurrence: occ), num: key)
        }
        req.open(.word(WordRequest(text: text, strongs: t.strongs, morph: t.morph, book: book, chapter: chapter, verse: p[0], wordIndex: wi, origWord: ow)))
    }

    // MARK: - Панель действий

    private func keys() -> [String] {
        selected.sorted().map { MarksStore.key(book, chapter, $0) }
    }

    private func rangeText() -> String {
        let nums = selected.sorted()
        guard let first = nums.first, let last = nums.last else { return "" }
        if nums.count == 1 { return "\(first)" }
        if last - first + 1 == nums.count { return "\(first)-\(last)" }
        return nums.map(String.init).joined(separator: ", ")
    }

    private func addToSermon(_ id: String, _ verses: [Verse]) {
        let items = verses.filter { selected.contains($0.num) }.map {
            VerseItem(book: book, chapter: chapter, verse: $0.num, text: Markup.plain($0.text), moduleId: module.id)
        }
        sermons.addVerses(to: id, items: items, moduleId: module.id)
        selected = []
        show("Добавлено в проповедь")
    }

    private func quote(_ verses: [Verse]) -> String {
        let text = verses.filter { selected.contains($0.num) }.map { Markup.plain($0.text) }.joined(separator: " ")
        let short = Books.info(book)?.short ?? bookName
        return "\"\(text)\" - \(short) \(chapter):\(rangeText())"
    }

    /// Название в окне «Поделиться»: место выделенных стихов
    private func shareTitle(_ verses: [Verse]) -> String {
        "\(Books.info(book)?.short ?? bookName) \(chapter):\(rangeText())"
    }

    private func toggleFavorites(_ verses: [Verse], _ favorite: Bool) {
        for v in verses where selected.contains(v.num) && marks.isFavorite(MarksStore.key(book, chapter, v.num)) == favorite {
            marks.toggleFavorite(book, chapter, v.num, text: Markup.plain(v.text))
        }
        selected = []
    }

    /// Действие доступно для этого выделения (часть кнопок — только для одного стиха)
    private func selAvailable(_ a: SelAction, first: Int) -> Bool {
        switch a {
        case .part: selected.count == 1 && readingStyle != "pages"
        case .guide, .xrefs: selected.count == 1
        case .manuscripts: selected.count == 1 && Manuscripts.has(book, chapter, first)
        case .variants: selected.count == 1 && Books.info(book)?.t == "NT"
        default: true
        }
    }

    /// Подпись и значок с учётом состояния: стих уже любимый или с закладкой — кнопка убирает
    private func selLook(_ a: SelAction, favorite: Bool, bookmarked: Bool) -> (String, String) {
        switch a {
        case .favorite: favorite ? ("Убрать из любимых", "heart.fill") : (a.title, a.icon)
        case .bookmark: bookmarked ? ("Убрать закладку", "bookmark.slash") : (a.title, a.icon)
        default: (a.title, a.icon)
        }
    }

    private func selPerform(_ a: SelAction, _ verses: [Verse], first: Int, favorite: Bool, bookmarked: Bool) {
        switch a {
        case .listen:
            Task { await audio.listen(store: store, moduleId: module.id, from: Place(book: book, chapter: chapter, verse: first)) }
            selected = []
        case .sermon:
            sermonPick = SermonPick { id in addToSermon(id, verses) }
        case .part:
            partVerse = first
            partFrom = nil
            partTo = nil
            selected = []
        case .interlinear: panel = .interlinear(first)
        // любимые — одной кнопкой для одного и для нескольких стихов (все уже любимые — убирает)
        case .favorite: toggleFavorites(verses, favorite)
        case .bookmark:
            if let v = verses.first(where: { $0.num == first }) {
                marks.toggleBookmark(book, chapter, v.num, text: String(Markup.plain(v.text).prefix(160)))
                show(bookmarked ? "Закладка удалена" : "Закладка: \(Books.info(book)?.short ?? bookName) \(chapter):\(first)")
            }
            selected = []
        case .note:
            noteText = marks.note(MarksStore.key(book, chapter, first)) ?? ""
            noteVerse = first
        case .copy:
            UIPasteboard.general.string = quote(verses)
            show(selected.count > 1 ? "Скопировано стихов: \(selected.count)" : "Стих скопирован")
            selected = []
        case .collect:
            collectItems = verses.filter { selected.contains($0.num) }.map {
                MarkItem(book: book, chapter: chapter, verse: $0.num, text: Markup.plain($0.text))
            }
            panel = .collect(first)
            selected = []
        case .guide: panel = .guide(first)
        // «Рукописи»: стих в древних рукописях со снимками (папирусы и кодексы НЗ, Синайский, Ленинградский)
        case .manuscripts: panel = .manuscripts(first)
        // «Разночтения»: стих НЗ в девяти печатных изданиях греческого текста
        case .variants: panel = .variants(first)
        case .commentary: panel = .commentary(first)
        case .xrefs: panel = .xrefs(first)
        case .compare: panel = .compare(first)
        case .image:
            let t = verses.filter { selected.contains($0.num) }.map { Markup.plain($0.text) }.joined(separator: " ")
            imageReq = ImageRequest(text: t, ref: "\(bookName) \(chapter):\(rangeText())")
            selected = []
        case .highlight, .share, .parallel: break // это меню и окно «Поделиться» — см. selItem
        }
    }

    @ViewBuilder private func highlightItems() -> some View {
        ForEach(hlColors) { c in
            Button {
                marks.setHighlight(keys: keys(), color: c.id)
                selected = []
            } label: {
                Label(marks.colorName(c), systemImage: "circle.fill")
            }
            .tint(c.color)
        }
        Button("Убрать выделение цветом", role: .destructive) {
            marks.setHighlight(keys: keys(), color: nil)
            selected = []
        }
    }

    @ViewBuilder private func parallelItems() -> some View {
        ForEach(store.bibles) { m in
            Button(m.name + " — " + m.title) {
                panes.addPane(after: pane.id, moduleId: m.id)
                selected = []
            }
        }
    }

    /// Действие кнопкой на панели (onBar) или пунктом меню «⋯»
    @ViewBuilder private func selItem(_ a: SelAction, _ verses: [Verse], first: Int, favorite: Bool, bookmarked: Bool, onBar: Bool) -> some View {
        let (title, icon) = selLook(a, favorite: favorite, bookmarked: bookmarked)
        let key = LocalizedStringKey(title)
        switch a {
        case .highlight:
            if onBar { Menu { highlightItems() } label: { barLabel(icon, key) }.tint(.primary) }
            else { Menu { highlightItems() } label: { Label(key, systemImage: icon) } }
        case .parallel:
            Group {
                if onBar { Menu { parallelItems() } label: { barLabel(icon, key) }.tint(.primary) }
                else { Menu { parallelItems() } label: { Label(key, systemImage: icon) } }
            }
            .disabled(panes.panes.count >= panes.paneLimit)
        case .share:
            if onBar { ShareLink(item: quote(verses), preview: SharePreview(shareTitle(verses))) { barLabel(icon, key) }.buttonStyle(.plain) }
            else { ShareLink(item: quote(verses), preview: SharePreview(shareTitle(verses))) { Label(key, systemImage: icon) } }
        default:
            if onBar { barButton(icon, key) { selPerform(a, verses, first: first, favorite: favorite, bookmarked: bookmarked) } }
            else { Button { selPerform(a, verses, first: first, favorite: favorite, bookmarked: bookmarked) } label: { Label(key, systemImage: icon) } }
        }
    }

    /// Панель под выделенными стихами: кнопки — по настройке «Кнопки выделения» (SelAction), остальное — в «⋯»
    private func selectionBar(_ verses: [Verse]) -> some View {
        let first = selected.sorted().first ?? 1
        let bookmarked = marks.isBookmarked(book, chapter, first)
        let favorite = !selected.isEmpty && selected.allSatisfy { marks.isFavorite(MarksStore.key(book, chapter, $0)) }
        let chosen = SelAction.parse(selActionsRaw)
        let onBar = chosen.filter { selAvailable($0, first: first) }
        let inMenu = SelAction.allCases.filter { !chosen.contains($0) && selAvailable($0, first: first) }
        return HStack(spacing: 4) {
            ForEach(onBar) { a in
                selItem(a, verses, first: first, favorite: favorite, bookmarked: bookmarked, onBar: true)
            }
            Menu {
                ForEach(inMenu) { a in
                    selItem(a, verses, first: first, favorite: favorite, bookmarked: bookmarked, onBar: false)
                }
                Divider()
                Button { editSelBar = true } label: { Label("Настроить кнопки…", systemImage: "slider.horizontal.3") }
                Button { selected = [] } label: { Label("Снять выделение", systemImage: "xmark") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 20))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 50)
            }
            .tint(.primary)
            .accessibilityLabel("Ещё")
        }
        .padding(.horizontal, 6)
        .glassEffect(.regular, in: Capsule())
        .padding(.bottom, 8)
    }

    private var noteEditor: some View {
        NavigationStack {
            TextEditor(text: $noteText)
                .padding(12)
                .navigationTitle("Заметка")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Отмена") { noteVerse = nil }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Сохранить") {
                            if let v = noteVerse { marks.setNote(MarksStore.key(book, chapter, v), noteText) }
                            noteVerse = nil
                            selected = []
                        }
                    }
                }
        }
        .presentationDetents([.medium])
        // Непрозрачный фон — внутри окна, а не presentationBackground: со своим presentationBackground система в iOS 26 не растягивает окно плавно из «парящего» вида на всю ширину (поднимается, а ширина прибавляется рывком)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }
}

/// Сравнение: один и тот же стих во всех установленных переводах
struct CompareSheet: View {
    @EnvironmentObject private var store: ModuleStore
    @Environment(\.dismiss) private var dismiss
    let book: String
    let chapter: Int
    /// выделенные стихи (один или несколько) — сравнивается весь отрывок
    let verses: [Int]

    /// «16–18, 20»
    private var rangeLabel: String {
        var out: [String] = []
        var i = 0
        while i < verses.count {
            var j = i
            while j + 1 < verses.count, verses[j + 1] == verses[j] + 1 { j += 1 }
            out.append(j > i ? "\(verses[i])–\(verses[j])" : "\(verses[i])")
            i = j + 1
        }
        return "\(Books.info(book)?.short ?? book) \(chapter):" + out.joined(separator: ", ")
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.bibles) { m in
                    let parts = verses.compactMap { v in store.verseText(module: m.id, book: book, chapter: chapter, verse: v).map { (v, $0) } }
                    if !parts.isEmpty {
                        Section {
                            ForEach(parts, id: \.0) { part in
                                Text(verses.count > 1 ? "\(part.0) \(part.1)" : part.1).font(.system(size: 18, design: .serif))
                                    .bidi(part.1)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        } header: {
                            Text("\(m.name) — \(m.title)")
                        }
                    }
                }
            }
            .navigationTitle("Сравнить переводы")
            .navigationSubtitle(rangeLabel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        // Непрозрачный фон — внутри окна, а не presentationBackground: со своим presentationBackground система в iOS 26 не растягивает окно плавно из «парящего» вида на всю ширину (поднимается, а ширина прибавляется рывком)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }
}

// MARK: - Навигатор

struct BookCategory {
    let title: String
    let color: Color
    let ids: [String]
}

let bookCategories: [BookCategory] = [
    BookCategory(title: "Пятикнижие", color: Color(red: 0.69, green: 0.48, blue: 0.18), ids: ["Gen", "Exod", "Lev", "Num", "Deut"]),
    BookCategory(title: "Исторические книги", color: Color(red: 0.42, green: 0.56, blue: 0.31), ids: ["Josh", "Judg", "Ruth", "1Sam", "2Sam", "1Kgs", "2Kgs", "1Chr", "2Chr", "Ezra", "Neh", "Esth"]),
    BookCategory(title: "Поэтические книги", color: Color(red: 0.25, green: 0.5, blue: 0.65), ids: ["Job", "Ps", "Prov", "Eccl", "Song"]),
    BookCategory(title: "Большие пророки", color: Color(red: 0.55, green: 0.29, blue: 0.49), ids: ["Isa", "Jer", "Lam", "Ezek", "Dan"]),
    BookCategory(title: "Малые пророки", color: Color(red: 0.69, green: 0.41, blue: 0.56), ids: ["Hos", "Joel", "Amos", "Obad", "Jonah", "Mic", "Nah", "Hab", "Zeph", "Hag", "Zech", "Mal"]),
    BookCategory(title: "Неканонические книги", color: Color(red: 0.54, green: 0.51, blue: 0.45), ids: ["PrMan", "1Esd", "Tob", "Jdt", "Wis", "Sir", "EpJer", "Bar", "1Macc", "2Macc", "3Macc", "2Esd"]),
    BookCategory(title: "Евангелия", color: Color(red: 0.75, green: 0.33, blue: 0.23), ids: ["Matt", "Mark", "Luke", "John"]),
    BookCategory(title: "Деяния и соборные послания", color: Color(red: 0.18, green: 0.56, blue: 0.51), ids: ["Acts", "Jas", "1Pet", "2Pet", "1John", "2John", "3John", "Jude"]),
    BookCategory(title: "Послания апостола Павла", color: Color(red: 0.29, green: 0.41, blue: 0.68), ids: ["Rom", "1Cor", "2Cor", "Gal", "Eph", "Phil", "Col", "1Thess", "2Thess", "1Tim", "2Tim", "Titus", "Phlm", "Heb"]),
    BookCategory(title: "Откровение", color: Color(red: 0.48, green: 0.33, blue: 0.66), ids: ["Rev"]),
]

private struct ChapterPick: Hashable {
    let book: ModuleBook
    let chapter: Int
}

/// Перейти: ссылка в поле, недавние книги, книги по разделам (цвет — раздел) → главы → стихи
struct GotoSheet: View {
    @EnvironmentObject private var store: ModuleStore
    let module: InstalledModule
    let recents: [String]
    let current: String
    let onPick: (String, Int, Int) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var linkError = false
    @State private var path = NavigationPath()
    /// Поиск по словам в тексте перевода (когда в поле не название книги): найденные стихи и исправления опечаток
    @State private var textHits: [SearchHit] = []
    @State private var textSuggestions: [QuerySuggestion] = []
    /// Для какого запроса готов поиск по тексту (пока не готов — вместо «ничего не найдено» крутится индикатор)
    @State private var textDone = ""
    // те же переключатели, что в основном поиске и в поиске по книге
    @AppStorage("searchWhole") private var searchWhole = false
    @AppStorage("searchOrdered") private var searchOrdered = false
    @AppStorage("searchAllModules") private var searchAllMods = false

    /// Другие переводы, в которых можно искать (оригиналы и подстрочники — нет)
    private var searchOthers: [InstalledModule] {
        store.bibles.filter { !$0.interlinear && !$0.online && $0.id != module.id && !["oshb", "byz-rp2018"].contains($0.id) }
    }

    /// Запрос вместе с настройками: смена любой настройки запускает поиск заново
    private var textKey: String { "\(query)|\(searchWhole)|\(searchOrdered)|\(searchAllMods)" }

    private func book(_ id: String) -> ModuleBook? {
        module.books.first { $0.id == id }
    }

    // MARK: - Поиск книги по словам

    private var query: String { link.trimmingCharacters(in: .whitespaces) }

    private static let bookQueryRe = try! NSRegularExpression(pattern: #"^\s*[1-4]?\s*([^\d\s:.,][^\d:,]*)?$"#)

    /// В поле — только название книги, без глав: «ин», «1 кор», «бытие»
    private var isBookQuery: Bool {
        guard !query.isEmpty else { return false }
        return Self.bookQueryRe.firstMatch(in: query, range: NSRange(location: 0, length: (query as NSString).length)) != nil
    }

    /// Нижний регистр, «ё» = «е», без пробелов и точек
    private func fold(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "ё", with: "е").filter { !$0.isWhitespace && $0 != "." }
    }

    /// Слова названия: «1-я Царств» → «1», «я», «царств»
    private func words(_ s: String) -> [String] {
        s.lowercased().replacingOccurrences(of: "ё", with: "е").split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// Книги, подходящие слову: сокращение или название с этого начала, любое слово названия («царств», «навин»),
    /// все сокращения (как в ссылках: «мф», «флп», «1кор»); точное сокращение — первым
    private var matches: [ModuleBook] {
        let k = fold(query)
        guard !k.isEmpty else { return [] }
        let alias = RefParser.findBook(query)
        let list = module.books.filter { b in
            b.id == alias || fold(b.short).hasPrefix(k) || fold(b.name).hasPrefix(k) || words(b.name).contains { $0.hasPrefix(k) }
        }
        guard let alias else { return list }
        return list.filter { $0.id == alias } + list.filter { $0.id != alias }
    }

    /// «Возможно, вы искали»: книги, близкие по написанию (опечатка, лишняя или пропущенная буква, перестановка)
    private var suggestions: [ModuleBook] {
        let q = Array(fold(query))
        guard q.count >= 3 else { return [] }
        let allowed = Fuzzy.allowed(q.count)
        var scored: [(score: Int, order: Int, book: ModuleBook)] = []
        for (i, b) in module.books.enumerated() {
            var best = Int.max
            for c in [fold(b.short), fold(b.name)] + words(b.name) {
                if let s = Fuzzy.score(q, Array(c), allowed: allowed) { best = min(best, s) }
            }
            if best != Int.max { scored.append((best, i, b)) }
        }
        scored.sort { $0.score != $1.score ? $0.score < $1.score : $0.order < $1.order }
        return scored.prefix(6).map(\.book)
    }

    /// Ссылка уже понятна («Ин 3:16») — куда приведёт «Перейти»
    private var refHit: (book: ModuleBook, chapter: Int, verse: Int)? {
        guard !query.isEmpty, !isBookQuery, let r = RefParser.parse(query), let b = book(r.book), r.chapter >= 1, r.chapter <= max(1, b.chapters) else { return nil }
        return (b, r.chapter, r.verse)
    }

    private func color(for id: String) -> Color {
        bookCategories.first { $0.ids.contains(id) }?.color ?? .gray
    }

    private func bookButton(_ b: ModuleBook, _ color: Color) -> some View {
        Button { path.append(b) } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(b.short.replacingOccurrences(of: ".", with: "")).font(.headline)
                    .foregroundStyle(b.id == current ? Color.white : Color.primary)
                Text(b.name).font(.caption).foregroundStyle(b.id == current ? Color.white.opacity(0.85) : Color.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .padding(.horizontal, 10)
            .background(b.id == current ? Color.accentColor : color.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func bookGrid(_ list: [ModuleBook]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
            ForEach(list) { b in bookButton(b, color(for: b.id)) }
        }
    }

    /// Результаты поиска по слову: подходящие книги; книги такой нет — стихи, где есть эти слова («слово стало»);
    /// и их нет — близкие по написанию слова и книги
    @ViewBuilder private var bookMatches: some View {
        let list = matches
        if !list.isEmpty {
            bookGrid(list)
        } else if textDone != textKey {
            // поиск по тексту: переключатели как в основном поиске
            if query.count >= 2 && !module.online { SearchOptionsCard(showAll: !searchOthers.isEmpty) }
            ProgressView().frame(maxWidth: .infinity).padding(.top, 8)
        } else if !textHits.isEmpty {
            SearchOptionsCard(showAll: !searchOthers.isEmpty)
            textResults
        } else {
            if query.count >= 2 && !module.online { SearchOptionsCard(showAll: !searchOthers.isEmpty) }
            Text("Ничего не найдено.").font(.subheadline).foregroundStyle(.secondary)
            let near = suggestions
            if !textSuggestions.isEmpty {
                SuggestionCard(items: textSuggestions.map { (text: $0.query, count: $0.count) }) { link = $0 }
            }
            if !near.isEmpty {
                if textSuggestions.isEmpty {
                    Label("Возможно, вы искали", systemImage: "sparkle.magnifyingglass")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 4)
                }
                bookGrid(near)
            }
        }
    }

    /// Стихи с этими словами: нажатие открывает стих
    private var textResults: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Найдено: \(textHits.count)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 6)
            ForEach(textHits.prefix(50), id: \.uid) { h in
                Button {
                    onPick(h.book, h.chapter, h.verse)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("\(book(h.book)?.short ?? h.book) \(h.chapter):\(h.verse)").font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                            if searchAllMods, let m = store.module(h.moduleId) {
                                Text(m.name).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                    .padding(.horizontal, 6).padding(.vertical, 1)
                                    .background(.fill.tertiary, in: Capsule())
                            }
                        }
                        PlateLabel(text: SearchEngine.highlightedNS(h.text, query: query, wholeWord: searchWhole))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider()
            }
        }
    }

    /// Ищет слова запроса в тексте открытого перевода (в фоне; индекс готовится один раз)
    private func runTextSearch() async {
        let q = query
        let finished = textKey
        guard q.count >= 2, isBookQuery, matches.isEmpty, !module.online else {
            textHits = []
            textSuggestions = []
            textDone = finished
            return
        }
        try? await Task.sleep(nanoseconds: 250_000_000)
        if Task.isCancelled { return }
        let list = (searchAllMods ? [module] + searchOthers : [module]).map { (id: $0.id, path: $0.path) }
        let order = module.books.enumerated().reduce(into: [String: Int]()) { $0[$1.element.id] = $1.offset }
        let whole = searchWhole
        let ordered = searchOrdered
        let found = await Task.detached(priority: .userInitiated) { () -> ([SearchHit], [QuerySuggestion]) in
            var all: [(order: Int, hit: SearchHit)] = []
            var indexes: [SearchIndex] = []
            for (n, t) in list.enumerated() {
                guard let idx = SearchIndex.index(path: t.path) else { continue }
                indexes.append(idx)
                let h = SearchEngine.run(index: idx, query: q, wholeWord: whole, ordered: ordered, books: nil)
                all.append(contentsOf: h.map { (order: n, hit: $0.tagged(t.id)) })
            }
            // несколько переводов: места по порядку, у одного места — переводы подряд
            if list.count > 1 {
                all.sort {
                    let b0 = order[$0.hit.book] ?? 999, b1 = order[$1.hit.book] ?? 999
                    if b0 != b1 { return b0 < b1 }
                    if $0.hit.chapter != $1.hit.chapter { return $0.hit.chapter < $1.hit.chapter }
                    if $0.hit.verse != $1.hit.verse { return $0.hit.verse < $1.hit.verse }
                    return $0.order < $1.order
                }
            }
            let hits = all.map(\.hit)
            let near = hits.isEmpty ? SearchEngine.suggestions(indexes: indexes, query: q, wholeWord: whole, ordered: ordered, books: nil) : []
            return (hits, near)
        }.value
        if Task.isCancelled { return }
        textHits = found.0
        textSuggestions = found.1
        textDone = finished
    }

    private func submitLink() {
        // только название книги («Ин», «бытие») — открываем её главы
        if isBookQuery {
            let alias = RefParser.findBook(query)
            if let only = module.books.first(where: { $0.id == alias }) ?? (matches.count == 1 ? matches.first : nil) {
                path.append(only)
                return
            }
        }
        guard let r = RefParser.parse(link), let b = book(r.book), r.chapter >= 1, r.chapter <= max(1, b.chapters) else {
            linkError = true
            return
        }
        onPick(r.book, r.chapter, r.verse)
        dismiss()
    }

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if linkError {
                        Text("Не нашёл такое место в этом переводе.").font(.footnote).foregroundStyle(.red)
                    }

                    // по слову: подходящие книги вместо списка разделов; по ссылке — кнопка «Перейти»
                    if isBookQuery {
                        bookMatches
                    } else if let hit = refHit {
                        let label = "\(hit.book.name) \(hit.chapter):\(hit.verse)"
                        Button {
                            onPick(hit.book.id, hit.chapter, hit.verse)
                            dismiss()
                        } label: {
                            Label("Перейти: \(label)", systemImage: "arrow.turn.down.right")
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.bordered)
                    }

                    let rec = isBookQuery ? [] : recents.compactMap { book($0) }
                    if !rec.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                Image(systemName: "clock").foregroundStyle(.secondary)
                                ForEach(rec) { b in
                                    Button { path.append(b) } label: {
                                        Text(b.name)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(b.id == current ? Color.white : Color.primary)
                                            .padding(.horizontal, 12)
                                            .padding(.vertical, 7)
                                            .background(b.id == current ? Color.accentColor : Color.primary.opacity(0.06), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .bleedingRow()
                    }

                    ForEach(isBookQuery ? [] : sections(), id: \.title) { sec in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Text(LocalizedStringKey(sec.title)).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                                ForEach(sec.books) { b in bookButton(b, sec.color) }
                            }
                        }
                    }
                }
                .padding(16)
            }
            // «Книга или ссылка» — внизу в стекле, над клавиатурой (как поиск в «Словаре»)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                BottomSearchField(text: $link, prompt: "Книга или ссылка: Ин 3:16", submitLabel: .go, onSubmit: submitLink) {
                    Button(action: submitLink) {
                        Image(systemName: "arrow.right.circle.fill").font(.title2)
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .disabled(link.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                .onChange(of: link) { _, _ in linkError = false }
            }
            .navigationTitle("Перейти")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Закрыть") { dismiss() }
                }
            }
            .task(id: textKey) { await runTextSearch() }
            .onAppear { if !module.online { SearchIndex.warm(path: module.path) } }
            .navigationDestination(for: ModuleBook.self) { b in
                ChapterGrid(module: module, book: b, onPick: { c in path.append(ChapterPick(book: b, chapter: c)) }, onVerse: { c, v in
                    onPick(b.id, c, v)
                    dismiss()
                })
            }
            .navigationDestination(for: ChapterPick.self) { p in
                VerseGrid(module: module, pick: p) { v in
                    onPick(p.book.id, p.chapter, v)
                    dismiss()
                }
            }
        }
    }

    private struct Section2 {
        let title: String
        let color: Color
        let books: [ModuleBook]
    }

    private func sections() -> [Section2] {
        var out: [Section2] = []
        var used = Set<String>()
        for c in bookCategories {
            let list = c.ids.compactMap { book($0) }
            list.forEach { used.insert($0.id) }
            if !list.isEmpty { out.append(Section2(title: c.title, color: c.color, books: list)) }
        }
        let rest = module.books.filter { !used.contains($0.id) }
        if !rest.isEmpty { out.append(Section2(title: "Другие книги", color: .gray, books: rest)) }
        return out
    }
}

/// Сетка номеров — глав и стихов: одинаковые кружки одного размера
struct NumberGrid: View {
    let numbers: [Int]
    let onPick: (Int) -> Void

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 56), spacing: 10)], spacing: 10) {
            ForEach(numbers, id: \.self) { n in
                Button { onPick(n) } label: {
                    Text("\(n)")
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
                .tint(.primary)
            }
        }
    }
}

/// Главы книги; строка поиска внизу ищет слово или часть стиха только в этой книге
struct ChapterGrid: View {
    let module: InstalledModule
    let book: ModuleBook
    let onPick: (Int) -> Void
    /// Нашли стих поиском: глава, стих
    let onVerse: (Int, Int) -> Void
    @State private var q = ""

    var body: some View {
        ScrollView {
            if q.trimmingCharacters(in: .whitespaces).isEmpty {
                NumberGrid(numbers: Array(1...max(1, book.chapters)), onPick: onPick)
                    .padding(16)
            } else {
                ScopedSearchResults(module: module, book: book.id, chapter: nil, query: q, onSuggestion: { q = $0 }, onPick: onVerse)
                    .padding(16)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(book.name)
        .navigationBarTitleDisplayMode(.inline)
        .bottomSearch($q, prompt: "Поиск в этой книге", isOn: !module.online)
        .onAppear { if !module.online { SearchIndex.warm(path: module.path) } }
    }
}

/// Результаты поиска слова или части стиха внутри книги (chapter == nil) или одной главы.
/// Сверху те же настройки, что на странице поиска (общие): целые слова, порядок слов, все модули
/// Три переключателя поиска (общие для основного поиска, поиска в книге и в «Перейти»)
struct SearchOptionsCard: View {
    let showAll: Bool
    @AppStorage("searchWhole") private var whole = false
    @AppStorage("searchOrdered") private var ordered = false
    @AppStorage("searchAllModules") private var allMods = false

    var body: some View {
        VStack(spacing: 0) {
            Toggle("Только целые слова", isOn: $whole)
                .padding(.horizontal, 16).padding(.vertical, 7)
            Divider().padding(.leading, 16)
            Toggle("Слова в заданном порядке", isOn: $ordered)
                .padding(.horizontal, 16).padding(.vertical, 7)
            if showAll {
                Divider().padding(.leading, 16)
                Toggle("Во всех модулях", isOn: $allMods)
                    .padding(.horizontal, 16).padding(.vertical, 7)
            }
        }
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

struct ScopedSearchResults: View {
    @EnvironmentObject private var store: ModuleStore
    let module: InstalledModule
    let book: String
    let chapter: Int?
    let query: String
    let onSuggestion: (String) -> Void
    /// Глава и стих найденного места
    let onPick: (Int, Int) -> Void
    @AppStorage("searchWhole") private var whole = false
    @AppStorage("searchOrdered") private var ordered = false
    @AppStorage("searchAllModules") private var allMods = false
    @State private var hits: [SearchHit] = []
    @State private var near: [QuerySuggestion] = []
    @State private var done: String?

    private var bookShort: String { module.books.first { $0.id == book }?.short ?? book }

    /// Другие переводы, в которых можно искать (оригиналы и подстрочники — нет)
    private var others: [InstalledModule] {
        store.bibles.filter { !$0.interlinear && !$0.online && $0.id != module.id && !["oshb", "byz-rp2018"].contains($0.id) }
    }

    /// Переводы для поиска: открытый — или все
    private var targets: [InstalledModule] {
        allMods ? [module] + others : [module]
    }

    /// Запрос вместе с настройками: смена любой настройки запускает поиск заново
    private var key: String { "\(query)|\(whole)|\(ordered)|\(allMods)" }

    private var options: some View {
        SearchOptionsCard(showAll: !others.isEmpty).padding(.bottom, 14)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            options
            if done != key {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 24)
            } else if hits.isEmpty {
                Text("Ничего не найдено.").font(.subheadline).foregroundStyle(.secondary)
                if !near.isEmpty {
                    SuggestionCard(items: near.map { (text: $0.query, count: $0.count) }, onPick: onSuggestion)
                        .padding(.top, 14)
                }
            } else {
                Text("Найдено: \(hits.count)").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.bottom, 6)
                ForEach(hits.prefix(100), id: \.uid) { h in
                    Button { onPick(h.chapter, h.verse) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("\(bookShort) \(h.chapter):\(h.verse)").font(.subheadline.weight(.semibold)).foregroundStyle(.tint)
                                if targets.count > 1, let m = store.module(h.moduleId) {
                                    Text(m.name).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                                        .padding(.horizontal, 6).padding(.vertical, 1)
                                        .background(.fill.tertiary, in: Capsule())
                                }
                            }
                            PlateLabel(text: SearchEngine.highlightedNS(h.text, query: query, wholeWord: whole))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider()
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: key) { await run() }
    }

    private func run() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        let finished = key
        guard q.count >= 2 else {
            hits = []
            near = []
            done = finished
            return
        }
        try? await Task.sleep(nanoseconds: 250_000_000)
        if Task.isCancelled { return }
        let list = targets.map { (id: $0.id, path: $0.path) }
        let book = book
        let chapter = chapter
        let whole = whole
        let ordered = ordered
        let r = await Task.detached(priority: .userInitiated) { () -> ([SearchHit], [QuerySuggestion]) in
            var all: [(order: Int, hit: SearchHit)] = []
            var indexes: [SearchIndex] = []
            for (n, t) in list.enumerated() {
                guard let idx = SearchIndex.index(path: t.path) else { continue }
                indexes.append(idx)
                var h = SearchEngine.run(index: idx, query: q, wholeWord: whole, ordered: ordered, books: [book])
                if let c = chapter { h = h.filter { $0.chapter == c } }
                all.append(contentsOf: h.map { (order: n, hit: $0.tagged(t.id)) })
            }
            // несколько переводов: места по порядку, у одного места — переводы подряд
            if list.count > 1 {
                all.sort {
                    if $0.hit.chapter != $1.hit.chapter { return $0.hit.chapter < $1.hit.chapter }
                    if $0.hit.verse != $1.hit.verse { return $0.hit.verse < $1.hit.verse }
                    return $0.order < $1.order
                }
            }
            let h = all.map(\.hit)
            var near: [QuerySuggestion] = []
            if h.isEmpty {
                near = SearchEngine.suggestions(indexes: indexes, query: q, wholeWord: whole, ordered: ordered, books: [book]).compactMap { s in
                    guard let c = chapter else { return s }
                    var n = 0
                    for idx in indexes {
                        n += SearchEngine.run(index: idx, query: s.query, wholeWord: whole, ordered: ordered, books: [book]).filter { $0.chapter == c }.count
                    }
                    return n > 0 ? QuerySuggestion(query: s.query, count: n) : nil
                }
            }
            return (h, near)
        }.value
        if Task.isCancelled { return }
        hits = r.0
        near = r.1
        done = finished
    }
}

/// Номера стихов главы; «Читать главу» — с начала
private struct VerseGrid: View {
    @EnvironmentObject private var store: ModuleStore
    let module: InstalledModule
    let pick: ChapterPick
    let onPick: (Int) -> Void
    @State private var q = ""

    var body: some View {
        let counts = store.verseCounts(module: module.id, book: pick.book.id)
        let n = counts[pick.chapter] ?? 0
        ScrollView {
            if q.trimmingCharacters(in: .whitespaces).isEmpty {
                VStack(spacing: 14) {
                    Button { onPick(0) } label: {
                        Label("Читать главу \(pick.chapter)", systemImage: "book")
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    .buttonStyle(.borderedProminent)
                    if n > 0 {
                        NumberGrid(numbers: Array(1...n), onPick: onPick)
                    }
                }
                .padding(16)
            } else {
                // слово или часть стиха — поиск только в этой главе
                ScopedSearchResults(module: module, book: pick.book.id, chapter: pick.chapter, query: q, onSuggestion: { q = $0 }, onPick: { _, v in onPick(v) })
                    .padding(16)
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("\(pick.book.name) \(pick.chapter)")
        .navigationBarTitleDisplayMode(.inline)
        .bottomSearch($q, prompt: "Поиск в этой главе", isOn: !module.online)
        .onAppear { if !module.online { SearchIndex.warm(path: module.path) } }
    }
}

/// Заголовки разделов («Христос Иисус пришёл в мир…»): по умолчанию — цветом акцента и мельче текста
enum HeadingStyle {
    static let defaultColor = "accent"
    static let defaultSize = 0.85
    static let colors: [(String, String)] = [("accent", "Акцент"), ("text", "Как текст"), ("muted", "Приглушённый")]

    static func color(_ id: String, _ pal: ThemePalette) -> Color {
        switch id {
        case "text": return pal.text
        // приглушённый — цвет текста с прозрачностью 50 % (цвет «muted» темы в некоторых темах почти как текст)
        case "muted": return pal.text.opacity(0.5)
        default: return pal.accent
        }
    }
}

/// Как выглядит текст стиха — общее для читалки и образца в «Оформлении»: образец собирается из тех же частей,
/// поэтому выглядит один в один (шрифты номера, меток и комментариев, отступы строки стиха, заголовок раздела)
enum ReaderStyle {
    /// отступы строки стиха внутри полей (под плашку выделения) и зазор заголовка раздела над стихом
    static let rowInsetH: CGFloat = 6
    static let rowInsetV: CGFloat = 3
    static let rowSpacing: CGFloat = 6
    /// отступ текста сверху и снизу внутри прокрутки
    static let textTop: CGFloat = 12

    static func numberFont(_ size: Double) -> UIFont { UIFont.systemFont(ofSize: size * 0.62, weight: .semibold) }
    static func supOffset(_ size: Double) -> CGFloat { size * 0.32 }
    /// шрифт значков после стиха: параллельные места, иллюстрации, толкования
    static func markFont(_ size: Double) -> UIFont { UIFont.systemFont(ofSize: size * 0.62, weight: .medium) }
    static func xrefText(_ n: Int) -> String { " ⇅\(n)" }

    static func paragraph(_ size: Double, _ lineHeight: Double, rtl: Bool) -> NSParagraphStyle {
        let ps = NSMutableParagraphStyle()
        ps.lineSpacing = size * (lineHeight - 1)
        // иврит, арабский и др. — справа налево
        if rtl {
            ps.baseWritingDirection = .rightToLeft
            ps.alignment = .natural
        }
        return ps
    }

    static func heading(_ h: String, family: String, size: Double, weight: Double, scale: Double, color: Color) -> some View {
        Text(h)
            .font(ReadingFonts.font(family, size: size * scale, weight: max(weight, 600)))
            .foregroundStyle(color)
            .padding(.top, 8)
    }

    /// Метка комментария после стиха: два пробела и серое название (первые два знака — промежуток)
    static func commentTag(_ name: String, size: Double, gapFont: UIFont, muted: UIColor) -> NSMutableAttributedString {
        let out = NSMutableAttributedString(string: "  ", attributes: [.font: gapFont])
        out.append(NSAttributedString(string: name, attributes: [.font: UIFont.systemFont(ofSize: size * 0.7, weight: .semibold), .foregroundColor: muted]))
        return out
    }

    /// Комментарий текстом под стихом: название цветом акцента и текст (свёрнутый — до 170 знаков)
    static func commentBelow(_ name: String, _ text: String, open: Bool, commentarySize: Double, lineHeight: Double, accent: UIColor, ink: UIColor, rtl: Bool) -> NSMutableAttributedString {
        let size = CGFloat(commentarySize) * 0.86
        let limit = 170
        let shown = open || text.count <= limit ? text : String(text.prefix(limit)) + "…"
        let ps = NSMutableParagraphStyle()
        ps.lineSpacing = size * (lineHeight - 1)
        ps.firstLineHeadIndent = 12
        ps.headIndent = 12
        ps.paragraphSpacingBefore = 3
        if rtl { ps.baseWritingDirection = .rightToLeft }
        let part = NSMutableAttributedString()
        part.append(NSAttributedString(string: "\n" + name + "  ", attributes: [.font: UIFont.systemFont(ofSize: size * 0.8, weight: .bold), .foregroundColor: accent]))
        part.append(NSAttributedString(string: shown, attributes: [.font: UIFont.systemFont(ofSize: size), .foregroundColor: ink.withAlphaComponent(0.78)]))
        part.addAttribute(.paragraphStyle, value: ps, range: NSRange(location: 0, length: part.length))
        return part
    }
}

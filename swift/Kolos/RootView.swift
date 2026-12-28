import SwiftUI

/// Вкладки нижнего меню. Поиск — системная вкладка iOS 26: круглая кнопка справа, которая раскрывается в поле поиска
/// (всё — от самой системы: стекло, клавиатура, сворачивание меню).
enum AppTab: Hashable {
    case plans, bible, saved, more, search
}

/// Нижнее меню уходит вниз целиком вместе с верхним (когда в чтении прокрутка вниз)
struct TabBarHider: ViewModifier {
    @ObservedObject var chrome: ChromeState
    let primary: UUID?
    let active: Bool

    func body(content: Content) -> some View {
        let hidden = active && (primary.flatMap { chrome.hidden[$0] } ?? false)
        content
            .background(TabBarSlider(hidden: hidden) { v in
                if abs(chrome.bottomShift - v) > 0.5 { chrome.bottomShift = v }
            })
    }
}

/// Нижнее меню физически уезжает вниз за край экрана и выезжает обратно (системное скрытие только растворяет его)
struct TabBarSlider: UIViewRepresentable {
    let hidden: Bool
    /// Измерено: на сколько опустить нижние кнопки, чтобы они встали на место меню
    var onMeasure: (CGFloat) -> Void = { _ in }

    func makeUIView(context: Context) -> Finder { Finder() }

    func updateUIView(_ v: Finder, context: Context) {
        v.onMeasure = onMeasure
        v.apply(hidden)
    }

    final class Finder: UIView {
        private var shown = false   // меню сейчас уехало
        var onMeasure: (CGFloat) -> Void = { _ in }

        /// Плашка меню — самый широкий видимый блок внутри панели, не во всю ширину экрана (меню в iOS 26 «парит»)
        private func platterBottom(_ tb: UITabBar, in win: UIWindow) -> CGFloat? {
            var best: (w: CGFloat, bottom: CGFloat)?
            func walk(_ v: UIView, _ depth: Int) {
                guard depth <= 5 else { return }
                for s in v.subviews where !s.isHidden && s.alpha > 0.05 {
                    let r = s.convert(s.bounds, to: win)
                    if r.width > 60, r.width < tb.bounds.width - 8, r.height > 36, r.height < 120 {
                        if best == nil || r.width > best!.w { best = (r.width, r.maxY) }
                    }
                    walk(s, depth + 1)
                }
            }
            walk(tb, 0)
            return best?.bottom
        }

        /// Нижний край кнопок сейчас — низ области содержимого (кнопки стоят у него с отступом 4)
        func measure() {
            guard !shown, let win = window, let tb = tabBar() else { return }
            let contentBottom = convert(bounds, to: win).maxY - 4
            var shift: CGFloat
            if let pb = platterBottom(tb, in: win) {
                shift = pb - contentBottom
            } else {
                shift = tb.frame.height - win.safeAreaInsets.bottom
            }
            if shift < 0 || shift > 200 { shift = max(0, tb.frame.height - win.safeAreaInsets.bottom) }
            onMeasure(shift)
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil { DispatchQueue.main.async { [weak self] in self?.measure() } }
            // ушли со вкладки — меню на месте
            if window == nil, shown, let tb = tabBar() {
                shown = false
                tb.layer.sublayerTransform = CATransform3DIdentity
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            DispatchQueue.main.async { [weak self] in self?.measure() }
        }

        private func tabBar() -> UITabBar? {
            var r: UIResponder? = self
            while let cur = r {
                if let tbc = cur as? UITabBarController { return tbc.tabBar }
                r = cur.next
            }
            return nil
        }

        func apply(_ hide: Bool) {
            #if DEBUG
            SyncTrace.write("T,apply,\(hide),shown=\(shown),found=\(tabBar() != nil)")
            #endif
            guard hide != shown, let tb = tabBar() else { return }
            shown = hide
            #if DEBUG
            SyncTrace.write("T,go,\(hide),frame=\(tb.frame),super=\(String(describing: type(of: tb.superview))),tr=\(tb.transform)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                SyncTrace.write("T,after,\(hide),frame=\(tb.frame),tr=\(tb.transform),alpha=\(tb.alpha),hidden=\(tb.isHidden)")
            }
            #endif
            // сдвигаем не саму панель (система при каждой раскладке возвращает ей место), а её содержимое
            let layer = tb.layer
            let from = layer.presentation()?.sublayerTransform ?? layer.sublayerTransform
            let to = hide ? CATransform3DMakeTranslation(0, 140, 0) : CATransform3DIdentity
            layer.sublayerTransform = to
            let anim = CABasicAnimation(keyPath: "sublayerTransform")
            anim.fromValue = NSValue(caTransform3D: from)
            anim.toValue = NSValue(caTransform3D: to)
            anim.duration = 0.2
            anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            layer.add(anim, forKey: "aobSlide")
        }

    }
}

struct RootView: View {
    // начальная вкладка (для проверки на симуляторе: -debugTab more|plans|saved|bible)
    @State private var tab: AppTab = Self.startTab()
    @State private var lastTab: AppTab = Self.startTab()
    @State private var query = ""
    @State private var showSearch = false
    /// Окно, из шапки которого открыли поиск (nil — из нижнего меню)
    @State private var searchTarget: UUID?
    @AppStorage("theme") private var theme = "system"
    @EnvironmentObject private var panes: PanesStore
    @EnvironmentObject private var audio: AudioEngine
    @EnvironmentObject private var store: ModuleStore
    @EnvironmentObject private var marks: MarksStore
    @EnvironmentObject private var plans: PlansStore
    /// Показан ли мини-проигрыватель: меняется с анимацией вслед за audio.active
    @State private var barOn = false
    @EnvironmentObject private var sermons: SermonStore
    @State private var debugView: String? = UserDefaults.standard.string(forKey: "debugView")
    /// первая установка основного перевода уже была — экран «Готовлю перевод…» больше не нужен
    @AppStorage("bootstrapped") private var bootstrapped = false
    @AppStorage("lastBuild") private var lastBuild = ""
    @AppStorage("interfaceLanguage") private var lang = "ru"
    @AppStorage("hideOnScroll") private var hideOnScroll = true
    /// Нижнее меню: что стоит слева и справа от «Библии» (настраивается в «Настройках»)
    @AppStorage(TabFunction.leftKey) private var tabLeft = TabFunction.home.rawValue
    @AppStorage(TabFunction.rightKey) private var tabRight = TabFunction.plans.rawValue
    @AppStorage(TabFunction.searchKey) private var searchInBar = false
    @AppStorage(TabFunction.orderKey) private var tabOrder = TabFunction.defaultOrder

    /// Тема приложения: «как в системе» — без принуждения; тёмные темы Flutter-версии (dark, ocean, black) — тёмная
    private var scheme: ColorScheme? {
        AppThemes.scheme(theme)
    }

    @ViewBuilder
    private var debugContent: some View {
        switch debugView {
        case "appearance": AppearanceView()
        case "settings": SettingsView()
        case "mydata": MyDataView()
        case "about": AboutView()
        case "news": NewsView()
        case "help": HelpView()
        case "library": ModulesList(selected: panes.primaryBinding()).navigationTitle("Библиотека")
        case "dictionary": DictionaryView()
        case "maps": MapsView()
        case "audio": AudioSettingsView()
        case "sermons": SermonsView()
        default: EmptyView()
        }
    }

    /// 28.12.2026: «Главная» — первым пунктом меню (на месте «Планов»; планы — блоком на «Главной»). Один раз и только
    /// у тех, у кого слева стояли «Планы» (как было по умолчанию); выбор в «Настройках» после этого не трогаем
    private static func migrateHomeTab() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "homeTabMigrated") else { return }
        d.set(true, forKey: "homeTabMigrated")
        let left = d.string(forKey: TabFunction.leftKey)
        if left == nil || left == TabFunction.plans.rawValue { d.set(TabFunction.home.rawValue, forKey: TabFunction.leftKey) }
    }

    /// 28.12.2026: справа в меню — «Планы» вместо «Закладок» (закладки — блоком на «Главной» и в «Ещё»). Один раз и
    /// только у тех, у кого там стояли «Закладки»
    private static func migratePlansTab() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "plansTabMigrated") else { return }
        d.set(true, forKey: "plansTabMigrated")
        let right = d.string(forKey: TabFunction.rightKey)
        if right == nil || right == TabFunction.saved.rawValue { d.set(TabFunction.plans.rawValue, forKey: TabFunction.rightKey) }
    }

    private static func startTab() -> AppTab {
        migrateHomeTab()
        migratePlansTab()
        switch UserDefaults.standard.string(forKey: "debugTab") {
        case "more": return .more
        case "plans": return .plans
        case "saved": return .saved
        default: return .bible
        }
    }

    /// Подписи пунктов меню одной ширины (см. TabTitles)
    private var barTitles: [String: String] {
        var raw: [String: String] = ["B": TabTitles.localized("Библия", lang: lang), "M": TabTitles.localized("Ещё", lang: lang)]
        if searchInBar { raw["S"] = TabTitles.localized("Поиск", lang: lang) }
        let l = TabFunction.of(tabLeft), r = TabFunction.of(tabRight)
        if l != .none { raw["L"] = TabTitles.localized(l.barTitle, lang: lang) }
        if r != .none { raw["R"] = TabTitles.localized(r.barTitle, lang: lang) }
        return TabTitles.equalWidth(raw, separateSearch: !searchInBar)
    }

    /// Один пункт нижнего меню: «L» и «R» — выбранные разделы (пусто — нет пункта), «B» — Библия, «M» — Ещё, «S» — поиск
    @TabContentBuilder<AppTab> private func tabItem(_ token: String) -> some TabContent<AppTab> {
        if token == "L" {
            if TabFunction.of(tabLeft) != .none {
                Tab(barTitles["L"] ?? "", systemImage: TabFunction.of(tabLeft).symbol, value: AppTab.plans) { TabFunction.of(tabLeft).screen }
            }
        } else if token == "R" {
            if TabFunction.of(tabRight) != .none {
                Tab(barTitles["R"] ?? "", systemImage: TabFunction.of(tabRight).symbol, value: AppTab.saved) { TabFunction.of(tabRight).screen }
            }
        } else if token == "B" {
            Tab(barTitles["B"] ?? "", systemImage: "book", value: AppTab.bible) {
                // уход нижнего меню задаётся изнутри вкладки — так его понимает система
                ReaderView()
                    .modifier(TabBarHider(chrome: panes.chrome, primary: panes.panes.first?.id, active: hideOnScroll && tab == .bible))
            }
        } else if token == "M" {
            Tab(barTitles["M"] ?? "", systemImage: "line.3.horizontal", value: AppTab.more) {
                MoreView()
            }
        } else {
            Tab(barTitles["S"] ?? "", systemImage: "magnifyingglass", value: AppTab.search) {
                Color.clear
            }
        }
    }

    /// Открыть место в чтении: в окне, с которым работали последним
    private func open(_ book: String, _ chapter: Int, _ verse: Int) {
        panes.open(book, chapter, verse)
        showSearch = false
        tab = .bible
        lastTab = .bible
    }

    /// То же, но в выбранное окно (из поиска) или в новое
    private func openIn(_ target: PaneTarget, _ book: String, _ chapter: Int, _ verse: Int) {
        panes.openIn(target, book, chapter, verse)
        showSearch = false
        tab = .bible
        lastTab = .bible
    }

    var body: some View {
        // названия книг и «Глава N» — на языке интерфейса: ставится до того, как строятся вкладки
        let _ = BookLocale.set(lang)
        TabView(selection: $tab) {
            // пункты — в порядке, который выбран в «Настройках» (поиск пунктом — только если он в меню)
            ForEach(TabFunction.parseOrder(tabOrder).filter { searchInBar || $0 != "S" }, id: \.self) { token in
                tabItem(token)
            }
            // поиск отдельной круглой кнопкой справа; нажатие в обоих случаях открывает поиск
            if !searchInBar {
                Tab(value: AppTab.search, role: .search) {
                    Color.clear
                }
            }
        }
        // при прокрутке вниз нижнее меню (вместе с поиском) уходит вниз целиком, как и верхнее, при прокрутке вверх — возвращается
        .tabBarMinimizeBehavior(.never)
        // мини-проигрыватель над нижним меню, пока идёт аудио
        .modifier(AudioAccessory(active: barOn))
        // мини-проигрыватель выезжает снизу плавно (стеклянная плашка растёт из нижнего меню), а не появляется рывком
        .onChange(of: audio.active) { _, on in
            withAnimation(.spring(response: 0.5, dampingFraction: 0.86)) { barOn = on }
        }
        .onAppear { barOn = audio.active }
        // проверка на симуляторе: -debugView appearance|settings|mydata|about|news|help|library|dictionary|maps|audio|sermons
        .sheet(isPresented: Binding(get: { debugView != nil }, set: { if !$0 { debugView = nil } })) {
            NavigationStack { debugContent }
        }
        .onAppear {
            if let q = UserDefaults.standard.string(forKey: "debugSearch") {
                query = q
                showSearch = true
            }
        }
        // при запуске — сразу Библия, без приветствия (по просьбе владельца, 24.11.2026)
        // родные названия книг у ранее установленных переводов helloao — из источника, в фоне
        .task { await store.backfillNativeNames() }
        .task {
            // перед обновлением приложения — копия данных (последние 5)
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
            if !lastBuild.isEmpty, lastBuild != build {
                UserData.snapshot("до обновления с версии \(lastBuild)", marks: marks, plans: plans, sermons: sermons)
            }
            lastBuild = build
            // данные Flutter-версии (если приложение стоит поверх неё): настройки и язык — один раз
            let ud = UserDefaults.standard
            if !ud.bool(forKey: "flutterImported") {
                if let s = ud.string(forKey: "flutter.settings") { UserData.applySettings(s) }
                if let l = ud.string(forKey: "flutter.lang"), interfaceLanguages.contains(where: { $0.0 == l }) {
                    lang = l
                } else if ud.object(forKey: "interfaceLanguage") == nil {
                    // первый запуск — язык телефона, если он есть среди наших (как во Flutter-версии)
                    for pref in Locale.preferredLanguages {
                        let code = String(pref.prefix { $0 != "-" && $0 != "_" })
                        if interfaceLanguages.contains(where: { $0.0 == code }) {
                            lang = code
                            break
                        }
                    }
                }
                ud.set(true, forKey: "flutterImported")
            }
            Reminders.schedule(plans.plans)
            // снимки для магазина: -debugRef John.3.16 открывает место в первой панели
            if let r = UserDefaults.standard.string(forKey: "debugRef"), let o = OsisRef(r), let first = panes.panes.first {
                panes.go(first.id, o.book, o.chapter, o.verse)
            }
            // модули, вложенные в сборку (если есть), затем первый запуск: основной перевод и остальное в фоне
            await store.installBundled()
            await store.fixItalicStrongsIndex()
            await Starter.run(store: store, lang: lang)
        }
        // первый запуск: пока нет ни одного перевода — экран установки; появился — открывается читалка
        .overlay {
            if !bootstrapped && store.bibles.isEmpty {
                BootstrapView {
                    Task {
                        store.catalogError = nil
                        await store.loadCatalog()
                        await Starter.run(store: store, lang: lang)
                    }
                }
                .transition(.opacity)
            }
        }
        .onAppear { if !store.bibles.isEmpty { bootstrapped = true } }
        .onChange(of: store.bibles.count) { _, n in
            if n > 0 { bootstrapped = true }
        }
        // кнопка поиска в меню — вход: страница поиска открывается поверх меню со своей нижней панелью
        // (слева всегда «назад», рядом системное поле поиска), а выбранной остаётся прежняя вкладка
        .onChange(of: tab) { _, new in
            if new == .search {
                searchTarget = nil
                tab = lastTab
                // страница поиска появляется сразу, без анимации выезда — как системная вкладка, и клавиатура
                // не ждёт окончания анимации
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { showSearch = true }
            } else {
                lastTab = new
            }
        }
        .fullScreenCover(isPresented: $showSearch) {
            SearchPage(query: $query, onClose: { showSearch = false }, onOpen: openIn, preset: searchTarget)
                .preferredColorScheme(scheme)
                // фон окна прозрачный: когда страницу смахивают вправо, под ней видна прежняя страница
                .presentationBackground(.clear)
        }
        .environment(\.openVerse, OpenVerse(run: open))
        .environment(\.openSearch, OpenSearch(run: { id in
            // из шапки окна — найденное откроется в этом окне; из нижнего меню — в том, с которым работали последним
            searchTarget = id
            var t = Transaction()
            t.disablesAnimations = true
            withTransaction(t) { showSearch = true }
        }))
        .environment(\.readerPalette, AppThemes.palette(theme))
        .environment(\.locale, Locale(identifier: lang == "zh" ? "zh-Hans" : lang))
        .tint(theme == "system" ? nil : AppThemes.palette(theme).accent)
        .preferredColorScheme(scheme)
    }
}

/// Мини-проигрыватель над нижним меню: на iOS 26.1 и новее — только пока идёт аудио
private struct AudioAccessory: ViewModifier {
    let active: Bool

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: active) { AudioBar() }
        } else {
            content.tabViewBottomAccessory { AudioBar() }
        }
    }
}

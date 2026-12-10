import SwiftUI
import UniformTypeIdentifiers

private struct LangGroup: Identifiable {
    let code: String
    let title: String
    let entries: [CatalogEntry]
    var id: String { code }
}

/// Библиотека переводов: установленные (выбрать, удалить свайпом) и каталог по языкам
struct ModulesList: View {
    @EnvironmentObject private var store: ModuleStore
    @Binding var selected: String
    /// Нажатие на перевод открывает его в чтении (там же, где читали) и переходит в «Библию»;
    /// false — в выборе перевода окна: только выбрать (окно выбора само закроется)
    var opensReader = true
    @Environment(\.openVerse) private var openVerse
    @Environment(\.dismiss) private var dismiss
    @State private var kind = "bible"
    @State private var importing = false
    @State private var importError: String?
    @State private var query = ""
    @State private var sourceText = ""
    /// Окно «О модуле» (зажать модуль → «О модуле»)
    @State private var about: ModuleAbout?
    @EnvironmentObject private var panes: PanesStore

    private let kinds: [(String, String)] = [("bible", "Переводы"), ("dictionary", "Словари"), ("commentary", "Толкования"), ("crossrefs", "Параллельные места"), ("audio", "Аудио")]

    @State private var lang = "all"
    /// Раздел: вся Библия (без отбора), с Ветхим Заветом, с Новым, с неканоническими книгами («all» / «ot» / «nt» / «dc»)
    @State private var testament = "all"
    /// Вид перевода: все, обычные или только подстрочники («all» / «plain» / «il»)
    @State private var form = "all"
    /// Что показывать: все, только установленные или только не установленные («all» / «installed» / «missing»)
    @AppStorage("modulesShow") private var show = "all"

    /// Списки считаются один раз при смене типа, языка, поиска и каталога — а не при каждой перерисовке окна
    /// (в каталоге больше тысячи переводов; пересчёт на каждое изменение панелей за окном заметно тормозил выбор перевода)
    private struct Cache {
        var installed: [InstalledModule] = []
        /// Избранные переводы (звёздочка) — своим блоком над установленными, в порядке избранного
        var favorites: [InstalledModule] = []
        var languages: [String] = []
        var groups: [LangGroup] = []
    }

    @State private var cache = Cache()
    private static let ruLocale = Locale(identifier: "ru")
    nonisolated(unsafe) private static var nameMemo: [String: String] = [:]

    private var shownInstalled: [InstalledModule] { cache.installed }
    private var languages: [String] { cache.languages }
    private var groups: [LangGroup] { cache.groups }

    private func langName(_ code: String) -> String {
        if code == "grc" || code == "el" { return DictLang.name(code) }
        if let n = Self.nameMemo[code] { return n }
        // редкие языки переводов helloao системе незнакомы — тогда английское название из каталога
        let sys = Self.ruLocale.localizedString(forLanguageCode: code)
        let n = (sys != nil && sys != code) ? sys! : (store.catalogLangNames[code] ?? code)
        let out = n.prefix(1).uppercased() + n.dropFirst()
        if sys != nil && sys != code || store.catalogLangNames[code] != nil { Self.nameMemo[code] = out }
        return out
    }

    /// Подходит ли перевод с таким составом под выбранный завет: «Ветхий» — где есть Ветхий (один или вместе с Новым),
    /// «Новый» — где есть Новый (один или вместе с Ветхим), «Оба» — где есть и тот и другой. Не переводам фильтр не мешает
    private func fits(_ scope: Set<String>) -> Bool {
        guard kind == "bible" else { return true }
        switch testament {
        case "ot": return scope.contains("ot")
        case "nt": return scope.contains("nt")
        case "dc": return scope.contains("dc")
        default: return true
        }
    }

    /// Подстрочник — по имени модуля или по названию (Винокуров, синодальный, к Вульгате и добавленные из файла)
    private func fitsForm(_ id: String, _ title: String) -> Bool {
        guard kind == "bible", form != "all" else { return true }
        let interlinear = id.hasSuffix("interlinear") || title.range(of: "подстрочн|interlinear", options: [.regularExpression, .caseInsensitive]) != nil
        return interlinear == (form == "il")
    }

    /// Перейти к переводу: в чтении — то же место, где читали; нет его в этом переводе — первая книга, глава 1, стих 1
    private func go(_ m: InstalledModule) {
        guard opensReader else {
            selected = m.id
            return
        }
        guard let p = panes.switchTo(m.id, store) else { return }
        openVerse(p.book, p.chapter, max(p.verse, 1))
        dismiss()
    }

    /// Удаление без рывка: строка сразу плавно уходит из списка, а само удаление (общий список модулей — от него
    /// перерисовываются все экраны) и пересчёт каталога — после анимации
    private func removeModule(_ id: String) {
        withAnimation(.snappy(duration: 0.3)) {
            cache.installed.removeAll { $0.id == id }
            cache.favorites.removeAll { $0.id == id }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { store.remove(id) }
    }

    private func rebuild() {
        let installedHere = show == "missing" ? [] : store.allInstalled.filter { $0.type == kind && (lang == "all" || $0.language == lang) && fits($0.scope) && fitsForm($0.id, $0.title) }
        var set = Set(store.allInstalled.filter { $0.type == kind && fits($0.scope) && fitsForm($0.id, $0.title) }.map { $0.language })
        for e in store.catalog where e.type == kind && e.downloadable && fits(e.scope) && fitsForm(e.id, e.title) { set.insert(e.language) }
        let langs = set.map { ($0, langName($0)) }.sorted { a, b in
            if (a.0 == "ru") != (b.0 == "ru") { return a.0 == "ru" }
            return a.1 < b.1
        }.map { $0.0 }
        let installedIds = Set(store.allInstalled.map { $0.id })
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let list = show == "installed" ? [] : store.catalog.filter {
            $0.type == kind && $0.downloadable && !installedIds.contains($0.id) && (lang == "all" || $0.language == lang) && fits($0.scope) && fitsForm($0.id, $0.title)
                && (q.isEmpty || $0.name.lowercased().contains(q) || $0.title.lowercased().contains(q) || langName($0.language).lowercased().contains(q))
        }
        let by = Dictionary(grouping: list, by: { $0.language })
        let grp = by.keys
            .sorted { a, b in
                if (a == "ru") != (b == "ru") { return a == "ru" }
                return a < b
            }
            .map { LangGroup(code: $0, title: langName($0), entries: by[$0] ?? []) }
        // избранные — отдельно; остальные установленные: сначала те, с которыми работали последними (скачали, обновили,
        // открыли в окне), дальше — по давности; без отметки — в прежнем порядке
        let favIds = kind == "bible" ? panes.favorites : []
        let favs = favIds.compactMap { id in installedHere.first { $0.id == id } }
        let recent = ModuleRecency.all()
        let rest = installedHere.enumerated()
            .filter { !favIds.contains($0.element.id) }
            .sorted { a, b in
                let x = recent[a.element.id] ?? 0, y = recent[b.element.id] ?? 0
                return x != y ? x > y : a.offset < b.offset
            }
            .map(\.element)
        cache = Cache(installed: rest, favorites: favs, languages: langs, groups: grp)
    }

    var body: some View {
        List {
            Section {
                Picker("Тип модуля", selection: $kind) {
                    ForEach(kinds, id: \.0) { k in
                        Text(LocalizedStringKey(k.1)).tag(k.0)
                    }
                }
                .pickerStyle(.menu)
                Picker("Язык модуля", selection: $lang) {
                    Text("Все языки").tag("all")
                    ForEach(languages, id: \.self) { l in
                        Text(langName(l)).tag(l)
                    }
                }
                .pickerStyle(.menu)
                if kind == "bible" {
                    Picker("Раздел", selection: $testament) {
                        Text("Вся Библия").tag("all")
                        Text("Ветхий Завет").tag("ot")
                        Text("Новый Завет").tag("nt")
                        Text("Неканон").tag("dc")
                    }
                    .pickerStyle(.menu)
                    Picker("Вид перевода", selection: $form) {
                        Text("Все").tag("all")
                        Text("Обычные переводы").tag("plain")
                        Text("Подстрочники").tag("il")
                    }
                    .pickerStyle(.menu)
                }
                Picker("Показывать", selection: $show) {
                    Text("Все").tag("all")
                    Text("Установленные").tag("installed")
                    Text("Не установленные").tag("missing")
                }
                .pickerStyle(.menu)
                .onChange(of: show) { _, _ in rebuild() }
                .onChange(of: kind) { _, _ in
                    lang = "all"
                    testament = "all"
                    form = "all"
                    rebuild()
                }
                .onChange(of: form) { _, _ in
                    rebuild()
                    if lang != "all", !cache.languages.contains(lang) {
                        lang = "all"
                        rebuild()
                    }
                }
                .onChange(of: lang) { _, _ in rebuild() }
                .onChange(of: testament) { _, _ in
                    // выбранного языка в отфильтрованном списке может не оказаться — тогда «Все языки»
                    rebuild()
                    if lang != "all", !cache.languages.contains(lang) {
                        lang = "all"
                        rebuild()
                    }
                }
            }
            if !cache.favorites.isEmpty {
                Section("Избранные") {
                    ForEach(cache.favorites) { m in installedRow(m) }
                }
            }
            if !shownInstalled.isEmpty {
                Section("Установленные") {
                    ForEach(shownInstalled) { m in installedRow(m) }
                }
            }
            if store.catalogLoading && store.catalog.isEmpty {
                Section {
                    HStack {
                        ProgressView()
                        Text("Загрузка каталога…").foregroundStyle(.secondary)
                    }
                }
            }
            if let e = store.catalogError {
                Section {
                    Text(e).foregroundStyle(.red)
                    Button("Повторить") { Task { await store.loadCatalog() } }
                }
            }
            ForEach(groups) { g in
                Section(g.title) {
                    ForEach(g.entries) { e in
                        row(e)
                    }
                }
            }
            Section {
                TextField("https://…/catalog.json", text: $sourceText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                Button("Подключить") {
                    store.setCatalogSource(sourceText)
                    Task { await store.loadCatalog() }
                }
                .disabled(sourceText.trimmingCharacters(in: .whitespaces).isEmpty)
                if !store.catalogSource.isEmpty {
                    Button("Встроенный каталог") {
                        sourceText = ""
                        store.setCatalogSource("")
                        Task { await store.loadCatalog() }
                    }
                }
                Button("Обновить список") { Task { await store.loadCatalog() } }
            } header: {
                Text("Источник каталога")
            } footer: {
                Text(store.catalogSource.isEmpty ? "Встроенный каталог" : store.catalogSource)
            }
        }
        .bottomSearch($query, prompt: "Поиск: Лопухин, Стронг, KJV…")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { importing = true } label: { Image(systemName: "square.and.arrow.down.on.square") }
                    .accessibilityLabel("Установить из файла")
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json, .gzip, .data]) { result in
            if case .success(let url) = result {
                Task { importError = await store.importFile(url) }
            }
        }
        .alert("Установка из файла", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("OK") {}
        } message: {
            Text(importError ?? "")
        }
        .sheet(item: $about) { ModuleAboutView(info: $0) }
        .onAppear { rebuild() }
        .onChange(of: query) { _, _ in rebuild() }
        .onChange(of: store.catalog.count) { _, _ in rebuild() }
        // удалили или поставили модуль — строки съезжают плавно, а не перескакивают
        .onChange(of: store.allInstalled) { _, _ in withAnimation(.snappy(duration: 0.3)) { rebuild() } }
        // отметили звёздочкой или сняли — перевод плавно переезжает между «Избранными» и «Установленными»
        .onChange(of: panes.favorites) { _, _ in withAnimation(.snappy(duration: 0.3)) { rebuild() } }
        .task {
            sourceText = store.catalogSource
            if store.catalog.isEmpty { await store.loadCatalog() }
        }
    }

    /// Установленный модуль: перевод — выбор и звёздочка «основной»; остальные — переключатель «включён»;
    /// «Обновить», когда в каталоге версия новее
    private func installedRow(_ m: InstalledModule) -> some View {
        let isBible = kind == "bible"
        let on = store.isEnabled(m.id)
        let primary = panes.isFavorite(m.id)
        return HStack {
            Button {
                if isBible { go(m) }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.name)
                            .font(.body.weight(isBible && m.id == selected ? .semibold : .regular))
                            .foregroundStyle(isBible && m.id == selected ? Color.accentColor : Color.primary)
                        Text(m.title).font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if let state = store.busy[m.id] {
                ProgressView()
                Text(state).font(.caption).foregroundStyle(.secondary)
            } else if store.hasUpdate(m), let e = store.catalogEntry(m.id) {
                Button("Обновить") { ModuleRecency.touch(e.id); Task { await store.install(e) } }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            if isBible {
                Button {
                    panes.toggleFavorite(m.id)
                } label: {
                    Image(systemName: primary ? "star.fill" : "star")
                        .foregroundStyle(primary ? Color.yellow : Color.secondary)
                        .symbolEffect(.bounce, value: primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(primary ? "Убрать из избранного" : "В избранное")
            } else {
                Toggle("", isOn: Binding(get: { on }, set: { store.setEnabled(m.id, $0) }))
                    .labelsHidden()
            }
        }
        .opacity(isBible || on ? 1 : 0.5)
        // удаление сразу, без окна подтверждения (модуль можно снова скачать здесь же)
        .swipeActions {
            Button("Удалить", role: .destructive) { removeModule(m.id) }
        }
        .contextMenu {
            if isBible {
                Button { go(m) } label: { Label("Перейти", systemImage: "arrow.right.circle") }
            }
            Button { about = ModuleAbout(m, catalog: store.catalogEntry(m.id)) } label: { Label("О модуле", systemImage: "info.circle") }
            if let e = store.catalogEntry(m.id), e.downloadable {
                Button { ModuleRecency.touch(e.id); Task { await store.install(e) } } label: { Label("Переустановить", systemImage: "arrow.clockwise") }
            }
            Button(role: .destructive) { removeModule(m.id) } label: { Label("Удалить", systemImage: "trash") }
        }
    }

    private func row(_ e: CatalogEntry) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(e.name)
                Text(e.title).font(.subheadline).foregroundStyle(.secondary)
                if e.size > 0 {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(e.size), countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer()
            if let state = store.busy[e.id] {
                ProgressView()
                Text(state).font(.caption).foregroundStyle(.secondary)
            } else {
                Button("Скачать") {
                    ModuleRecency.touch(e.id)
                    Task {
                        await store.install(e)
                        if e.type == "bible" && store.module(selected) == nil { selected = e.id }
                    }
                }
                .buttonStyle(.bordered)
            }
        }
        // зажать модуль каталога — «О модуле» (подробности до скачивания)
        .contextMenu {
            Button { about = ModuleAbout(e) } label: { Label("О модуле", systemImage: "info.circle") }
        }
    }
}

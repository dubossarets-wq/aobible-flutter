import SwiftUI

/// Быстрое окно выбора перевода: только установленные переводы (открывается сразу, без каталога из тысячи строк).
/// Избранные — наверху (звёздочкой можно отметить несколько), выбранный подсвечен плашкой цвета акцента.
/// Каталог для скачивания лежит на следующем экране и строится, только когда его открыли
struct TranslationPicker: View {
    @EnvironmentObject private var store: ModuleStore
    @EnvironmentObject private var panes: PanesStore
    let current: String
    /// Переводы, открытые сейчас во всех окнах (параллельное чтение) — тоже голубые
    var active: Set<String> = []
    /// Книга, которая должна быть в переводе (проигрыватель: текст к звучащей книге); у перевода её нет —
    /// строка бледная, с подписью «Нет этой книги», и не выбирается. nil — подходят все
    var book: String? = nil
    /// Выбрали перевод (окно закрывает вызывающий)
    let onPick: (String) -> Void
    /// Окно «О модуле» (зажать перевод → «О модуле»)
    @State private var about: ModuleAbout?
    /// Язык переводов: «all» — все (запоминается)
    @AppStorage("translationLang") private var lang = "all"

    private var bibles: [InstalledModule] { store.bibles.filter { !removing.contains($0.id) } }
    /// Удалённые, пока идёт анимация (из модулей их уберём после неё)
    @State private var removing: Set<String> = []

    /// Языки установленных переводов (русский — первым) и выбранный, даже если его переводы уже удалены
    private var langs: [String] { DictLang.list(bibles.map(\.language) + [lang]) }

    private func shown(_ m: InstalledModule) -> Bool { lang == "all" || m.language == lang }

    private func missing(_ m: InstalledModule) -> Bool {
        guard let book else { return false }
        return !m.books.contains { $0.id == book }
    }

    private var favs: [InstalledModule] {
        let all = bibles
        return panes.favorites.compactMap { id in all.first { $0.id == id } }.filter(shown)
    }

    /// Не избранные: сверху те, с которыми работали последними (скачали, обновили, открыли), дальше — по прежнему порядку
    private var others: [InstalledModule] {
        let f = Set(panes.favorites)
        let recent = ModuleRecency.all()
        let list = bibles.filter { !f.contains($0.id) && shown($0) }
        return list.enumerated().sorted { a, b in
            // без нужной книги — в конце списка
            let ma = missing(a.element), mb = missing(b.element)
            if ma != mb { return mb }
            let x = recent[a.element.id] ?? 0, y = recent[b.element.id] ?? 0
            return x != y ? x > y : a.offset < b.offset
        }.map(\.element)
    }

    var body: some View {
        List {
            // язык переводов — как в библиотеке модулей
            if langs.count > 1 {
                Section {
                    Picker("Язык модуля", selection: $lang) {
                        Text("Все языки").tag("all")
                        ForEach(langs, id: \.self) { l in Text(DictLang.name(l)).tag(l) }
                    }
                    .pickerStyle(.menu)
                }
            }
            if !favs.isEmpty {
                Section("Избранные") {
                    ForEach(favs) { row($0) }
                }
            }
            if others.isEmpty && favs.isEmpty {
                Section {
                    Text("Нет установленных переводов на этом языке. Другие можно скачать ниже.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if !others.isEmpty {
                Section(favs.isEmpty ? "Переводы" : "Остальные") {
                    ForEach(others) { row($0) }
                }
            }
            Section {
                NavigationLink {
                    ModulesList(selected: Binding(get: { current }, set: { onPick($0) }), opensReader: false)
                        .navigationTitle("Библиотека")
                        .navigationBarTitleDisplayMode(.inline)
                } label: {
                    Label("Скачать другие переводы", systemImage: "square.and.arrow.down")
                }
            } footer: {
                Text("Звёздочкой отметьте любимые переводы — они всегда наверху. Можно выбрать несколько.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        // как библиотека модулей: карточки со скруглёнными краями на сером фоне
        .listStyle(.insetGrouped)
        .animation(.snappy(duration: 0.3), value: panes.favorites)
        .animation(.snappy(duration: 0.3), value: lang)
        .sensoryFeedback(.selection, trigger: panes.favorites)
        .sheet(item: $about) { ModuleAboutView(info: $0) }
    }

    private func row(_ m: InstalledModule) -> some View {
        let isCurrent = m.id == current
        let isActive = isCurrent || active.contains(m.id)
        let fav = panes.isFavorite(m.id)
        let off = missing(m)
        return HStack(spacing: 12) {
            Button {
                onPick(m.id)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    // название и плашки: STRONG, язык, какие в переводе Заветы; не помещаются — переносятся
                    FlowLayout(spacing: 5) {
                        Text(m.name)
                            .font(.body.weight(isActive ? .semibold : .regular))
                            .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                        ForEach(tags(m), id: \.self) { tag($0) }
                    }
                    Text(plainTitle(m))
                        .font(.subheadline)
                        .foregroundStyle(isActive ? Color.accentColor.opacity(0.8) : Color.secondary)
                        .lineLimit(2)
                    if off {
                        Text("Нет этой книги")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .opacity(off ? 0.45 : 1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(off)
            Button {
                panes.toggleFavorite(m.id)
            } label: {
                Image(systemName: fav ? "star.fill" : "star")
                    .font(.title3)
                    .foregroundStyle(fav ? Color.yellow : Color.secondary.opacity(0.7))
                    .symbolEffect(.bounce, value: fav)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(fav ? "Убрать из избранного" : "В избранное")
        }
        // выбранный перевод — как в библиотеке модулей: название цветом акцента, без плашки
        .contextMenu {
            Button { onPick(m.id) } label: { Label("Перейти", systemImage: "arrow.right.circle") }
            Button { about = ModuleAbout(m, catalog: store.catalogEntry(m.id)) } label: { Label("О модуле", systemImage: "info.circle") }
            Button { panes.toggleFavorite(m.id) } label: {
                Label(fav ? "Убрать из избранного" : "В избранное", systemImage: fav ? "star.slash" : "star")
            }
            // последний перевод не удаляется — читать было бы нечего
            if bibles.count > 1 {
                Button(role: .destructive) { remove(m) } label: { Label("Удалить", systemImage: "trash") }
            }
        }
        .swipeActions {
            if bibles.count > 1 {
                Button("Удалить", role: .destructive) { remove(m) }
            }
        }
    }

    private func tags(_ m: InstalledModule) -> [String] {
        var out: [String] = []
        if m.strongs { out.append("STRONG") }
        out.append(DictLang.name(m.language).uppercased())
        let scope = m.scope
        if scope.contains("ot") { out.append(String(localized: "ВЗ")) }
        if scope.contains("nt") { out.append(String(localized: "НЗ")) }
        return out
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold))
            .kerning(0.5)
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(Color.accentColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 4))
            .frame(height: 22) // по высоте строки названия
    }

    /// Название без «номера Стронга» (есть плашка), без «— основной» (есть звёздочка) и без годов изданий
    private func plainTitle(_ m: InstalledModule) -> String {
        var s = m.title
        var patterns: [(String, String)] = []
        if m.strongs { patterns.append((#"\s*\(\s*с номерами Стронга\s*\)|\s+с номерами Стронга|,\s*(?:with\s+)?Strong['’]s numbers"#, "")) }
        patterns += [
            (#"\s*[—–-]\s*основной(?![а-яё])"#, ""),
            (#"(?:\s*,)?\s*(?<![0-9])(?:1[0-9]{3}|20[0-9]{2})(?![0-9])(?:\s*[–—\-/]\s*[0-9]{2,4})?(?:\s*гг?\.)?"#, ""),
            (#"\(\s*[,;]?\s*"#, "("),
            (#"\s*\(\)"#, ""),
        ]
        for (pattern, with) in patterns {
            s = s.replacingOccurrences(of: pattern, with: with, options: [.regularExpression, .caseInsensitive])
        }
        return s.trimmingCharacters(in: .whitespaces)
    }

    /// Удаление сразу, без окна подтверждения (перевод можно снова скачать в библиотеке)
    private func remove(_ m: InstalledModule) {
        if panes.isFavorite(m.id) { panes.toggleFavorite(m.id) }
        // строка уходит сразу и плавно, само удаление — после анимации (от него перерисовываются все экраны)
        withAnimation(.snappy(duration: 0.3)) { _ = removing.insert(m.id) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            store.remove(m.id)
            removing.remove(m.id)
        }
    }
}

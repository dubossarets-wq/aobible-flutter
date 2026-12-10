import SwiftUI

/// Сведения о модуле для окна «О модуле»: у установленного — из самого модуля, у каталожного — из каталога
struct ModuleAbout: Identifiable {
    let id: String
    let name: String
    let title: String
    let type: String
    let language: String
    let version: String
    /// версия в каталоге новее установленной
    var newer: String? = nil
    let about: String
    let author: String
    let license: String
    let source: String
    let size: Int64
    let installed: Bool
    var books: Int = 0
    var scope: Set<String> = []
    var strongs = false
    var interlinear = false

    init(_ m: InstalledModule, catalog: CatalogEntry?) {
        id = m.id
        name = m.name
        title = m.title
        type = m.type
        language = m.language
        version = m.version.isEmpty ? (m.catalogVersion ?? "") : m.version
        if let c = catalog, let v = m.catalogVersion, !c.version.isEmpty, c.version != v { newer = c.version }
        // у модулей, поставленных давно, описания и автора внутри может не быть — берём из каталога
        about = m.about.isEmpty ? (catalog?.about ?? "") : m.about
        author = m.author.isEmpty ? (catalog?.author ?? "") : m.author
        license = m.license.isEmpty ? (catalog?.license ?? "") : m.license
        source = m.source.isEmpty ? (catalog?.source ?? "") : m.source
        size = ((try? FileManager.default.attributesOfItem(atPath: m.path))?[.size] as? NSNumber)?.int64Value ?? 0
        installed = true
        books = m.books.count
        scope = m.scope
        strongs = m.strongs
        interlinear = m.interlinear
    }

    init(_ e: CatalogEntry) {
        id = e.id
        name = e.name
        title = e.title
        type = e.type
        language = e.language
        version = e.version
        about = e.about
        author = e.author
        license = e.license
        source = e.source
        size = Int64(e.size)
        installed = false
        scope = e.scope
        let f = e.json["features"] as? [String: Any]
        strongs = (f?["strongs"] as? Bool) == true
        interlinear = (f?["interlinear"] as? Bool) == true
    }
}

/// Окно «О модуле» (зажать модуль в библиотеке или в выборе перевода → «О модуле»)
struct ModuleAboutView: View {
    let info: ModuleAbout
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    private var typeName: LocalizedStringKey {
        switch info.type {
        case "bible": return "Перевод Библии"
        case "dictionary": return "Словарь"
        case "commentary": return "Толкования"
        case "crossrefs": return "Параллельные места"
        case "audio": return "Аудио"
        case "maps": return "Карты"
        default: return LocalizedStringKey(info.type)
        }
    }

    private var languageName: String {
        if info.language == "grc", Locale.current.language.languageCode?.identifier == "ru" { return "Греческий" }
        let n = Locale.current.localizedString(forLanguageCode: info.language) ?? info.language
        return n.prefix(1).uppercased() + n.dropFirst()
    }

    /// «66 книг · Ветхий и Новый Завет, неканонические»
    private var booksText: String {
        var parts: [String] = []
        if info.books > 0 {
            let n = info.books % 100, d = n % 10
            let w = (11...14).contains(n) ? "книг" : d == 1 ? "книга" : (2...4).contains(d) ? "книги" : "книг"
            parts.append("\(info.books) \(w)")
        }
        var s: [String] = []
        if info.scope.contains("ot") && info.scope.contains("nt") {
            s.append(String(localized: "Ветхий и Новый Завет"))
        } else if info.scope.contains("ot") {
            s.append(String(localized: "Ветхий Завет"))
        } else if info.scope.contains("nt") {
            s.append(String(localized: "Новый Завет"))
        }
        if info.scope.contains("dc") { s.append(String(localized: "неканонические книги")) }
        if !s.isEmpty { parts.append(s.joined(separator: ", ")) }
        return parts.joined(separator: " · ")
    }

    private var features: String {
        var f: [String] = []
        if info.interlinear { f.append(String(localized: "подстрочник")) }
        if info.strongs { f.append(String(localized: "номера Стронга")) }
        let s = f.joined(separator: ", ")
        return s.prefix(1).uppercased() + s.dropFirst()
    }

    /// Ссылки из поля «Источник» (их бывает несколько через «;»)
    private var links: [(String, URL)] {
        var seen = Set<String>()
        return info.source.components(separatedBy: CharacterSet(charactersIn: "; ")).compactMap { p in
            let t = p.trimmingCharacters(in: CharacterSet(charactersIn: " ,()"))
            guard t.hasPrefix("http"), let u = URL(string: t), seen.insert(t).inserted else { return nil }
            return (t, u)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(info.name).font(.title3.weight(.semibold))
                        if info.title != info.name {
                            Text(info.title).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 2)
                }
                if !info.about.isEmpty {
                    Section("Описание") {
                        Text(info.about).textSelection(.enabled)
                    }
                }
                Section {
                    LabeledContent("Тип") { Text(typeName) }
                    LabeledContent("Язык", value: languageName)
                    if !info.version.isEmpty {
                        LabeledContent("Версия", value: info.version)
                    }
                    if let n = info.newer {
                        LabeledContent("В библиотеке", value: String(localized: "версия \(n)"))
                    }
                    if info.size > 0 {
                        LabeledContent(info.installed ? LocalizedStringKey("Занимает") : LocalizedStringKey("Размер"),
                                       value: ByteCountFormatter.string(fromByteCount: info.size, countStyle: .file))
                    }
                    if info.type == "bible" && !booksText.isEmpty {
                        LabeledContent("Книги", value: booksText)
                    }
                    if !features.isEmpty {
                        LabeledContent("Особенности", value: features)
                    }
                    LabeledContent("Состояние") {
                        Text(info.installed ? "Установлен" : "Не установлен")
                    }
                }
                if !info.author.isEmpty {
                    Section("Авторы") {
                        Text(info.author).font(.subheadline).textSelection(.enabled)
                    }
                }
                if !info.license.isEmpty {
                    Section("Лицензия") {
                        Text(info.license).font(.subheadline).textSelection(.enabled)
                    }
                }
                if !info.source.isEmpty {
                    Section("Источник") {
                        // пояснение к источнику (кроме самих ссылок) — текстом, ссылки — кнопками
                        let rest = links.reduce(info.source) { $0.replacingOccurrences(of: $1.0, with: "") }
                            .trimmingCharacters(in: CharacterSet(charactersIn: " ;,()").union(.whitespacesAndNewlines))
                        if !rest.isEmpty {
                            Text(info.source).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        ForEach(links, id: \.0) { l in
                            Button { openURL(l.1) } label: {
                                Label(l.0, systemImage: "link").font(.subheadline).lineLimit(2)
                            }
                        }
                    }
                }
            }
            .navigationTitle("О модуле")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

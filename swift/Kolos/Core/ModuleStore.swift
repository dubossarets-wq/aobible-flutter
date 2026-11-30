import Compression
import Foundation
import SwiftUI

struct ModuleBook: Hashable, Identifiable {
    let id: String
    /// Названия из модуля (у переводов каталога — русские)
    let rawName: String
    let rawShort: String
    let chapters: Int
    /// Родное название книги (на языке перевода) — из самого модуля; пусто — у модуля его нет
    let native: String

    init(id: String, name: String, short: String, chapters: Int, native: String = "") {
        self.id = id
        rawName = name
        rawShort = short
        self.chapters = chapters
        self.native = native
    }

    /// Название над текстом: родное из модуля, иначе то, что записано в модуле как name (русское)
    var textName: String { native.isEmpty ? rawName : native }

    /// Названия на языке интерфейса (см. BookLocale)
    var name: String { BookLocale.name(id, rawName) }
    var short: String { BookLocale.short(id, rawShort) }
}

struct InstalledModule: Identifiable, Hashable {
    let id: String
    let name: String
    let title: String
    let language: String
    let type: String
    let path: String
    let books: [ModuleBook]
    /// Перевод по сети (без текста внутри файла) — пока не читается
    let online: Bool
    /// Для словарей: «strongs» (ключи — номера Стронга) или «words» (ключи — слова)
    var dictionaryKind: String = "words"
    /// В тексте перевода есть номера Стронга (по описанию модуля)
    var strongs: Bool = false
    var author: String = ""
    var license: String = ""
    var source: String = ""
    /// Подстрочник: у слов в тексте есть слово оригинала
    var interlinear: Bool = false
    /// Служебный модуль для окон («Подстрочник к Вульгате»): в списках переводов его нет
    var helper: Bool = false
    /// Версия из каталога, с которой модуль поставили (нет у импортированных из файла)
    var catalogVersion: String? = nil
    /// «Глава %d» и «Псалом %d» на языке перевода — из модуля; пусто — русские
    var chapterWord: String = ""
    var psalmWord: String = ""
    /// Описание модуля и его версия — для окна «О модуле»
    var about: String = ""
    var version: String = ""

    /// Что в переводе: «ot» — Ветхий Завет, «nt» — Новый, «dc» — неканонические (по книгам модуля)
    var scope: Set<String> {
        var out = Set<String>()
        for b in books {
            guard let i = Books.info(b.id) else { continue }
            out.insert(i.dc == true ? "dc" : (i.t == "NT" ? "nt" : "ot"))
        }
        return out
    }
}

struct CatalogEntry: Identifiable {
    let json: [String: Any]

    var id: String { json["id"] as? String ?? "" }
    var type: String { json["type"] as? String ?? "bible" }
    var name: String { json["name"] as? String ?? id }
    var title: String { json["title"] as? String ?? name }
    var language: String { json["language"] as? String ?? "ru" }
    var version: String { json["version"].map { "\($0)" } ?? "" }
    var about: String { json["description"] as? String ?? "" }
    var author: String { json["author"] as? String ?? "" }
    var license: String { json["license"] as? String ?? "" }
    var source: String { json["source"] as? String ?? "" }
    var url: String? { json["url"] as? String }
    var urlGz: String? { json["urlGz"] as? String }
    var size: Int { (json["sizeGz"] as? Int) ?? (json["size"] as? Int) ?? 0 }
    /// Что в переводе по описанию каталога: «ot», «nt», «dc» (считает сборка сайта по книгам файла)
    var scope: Set<String> { Set((json["scope"] as? [String]) ?? []) }
    /// Перевод bible.helloao.org: скачивается целиком с их сайта и перекладывается в формат модуля
    var isHelloao: Bool { json["helloao"] != nil }
    /// Название языка по-английски (у переводов helloao — для редких языков, которых нет в таблице системы)
    var languageEnglish: String? { (json["languageEnglish"] as? String) ?? (json["languageName"] as? String) }
    /// Перевод API.Bible: в приложение попадает список книг, главы читаются по сети
    var isOnline: Bool { json["online"] != nil }
    /// Можно добавить: скачать целиком одним файлом (или список книг перевода по сети)
    var downloadable: Bool {
        json["unavailable"] as? Bool != true && (url != nil || urlGz != nil)
    }
}

struct Verse: Identifiable {
    let num: Int
    let text: String
    var id: Int { num }
}

enum ConvertError: Error {
    case format
}

/// Модули: те же файлы .db (SQLite), что и у Flutter-версии, — лежат в «Application Support/modules»
@MainActor
final class ModuleStore: ObservableObject {
    /// Все модули на устройстве, в том числе выключенные
    @Published private(set) var allInstalled: [InstalledModule] = []
    /// Выключенные небиблейские модули (файл disabled.json — тот же, что у Flutter-версии): в списке они есть,
    /// а в словарях, толкованиях, параллельных местах, иллюстрациях и статистике — нет
    @Published private(set) var disabled: Set<String> = []
    @Published private(set) var catalog: [CatalogEntry] = []
    @Published var busy: [String: String] = [:]
    /// Английские названия языков модулей из каталога (код → название) — для редких языков переводов helloao
    @Published private(set) var catalogLangNames: [String: String] = [:]
    @Published var catalogLoading = false
    @Published var catalogError: String?
    /// «Устанавливаю модули: 3 из 15» — пока идёт стартовая установка
    @Published var starterStatus: String?

    let dir: URL
    private var opened: [String: SQLiteDB] = [:]

    /// Включённые модули
    var installed: [InstalledModule] { allInstalled.filter { !disabled.contains($0.id) } }

    private var disabledFile: URL { dir.appendingPathComponent("disabled.json") }

    func isEnabled(_ id: String) -> Bool { !disabled.contains(id) }

    func setEnabled(_ id: String, _ on: Bool) {
        if on { disabled.remove(id) } else { disabled.insert(id) }
        opened[id] = nil
        saveDisabled()
    }

    private func saveDisabled() {
        if let d = try? JSONSerialization.data(withJSONObject: disabled.sorted()) {
            try? d.write(to: disabledFile, options: .atomic)
        }
    }

    /// Запись каталога для установленного модуля
    func catalogEntry(_ id: String) -> CatalogEntry? { catalog.first { $0.id == id } }

    /// В каталоге версия новее той, с которой модуль поставили
    func hasUpdate(_ m: InstalledModule) -> Bool {
        guard let c = catalogEntry(m.id), c.downloadable, !c.version.isEmpty, let v = m.catalogVersion else { return false }
        return c.version != v
    }

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        dir = base.appendingPathComponent("modules", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        if let d = try? Data(contentsOf: dir.appendingPathComponent("disabled.json")),
           let ids = (try? JSONSerialization.jsonObject(with: d)) as? [String] {
            disabled = Set(ids)
        }
        scan()
    }

    /// Переводы Библии (в том числе читаемые по сети — главы приходят, когда их открывают)
    var bibles: [InstalledModule] {
        installed.filter { $0.type == "bible" && !$0.helper }
    }

    /// Сбросить открытую базу модуля — после записи в неё
    func forgetCached(_ id: String) { opened[id] = nil }

    func module(_ id: String) -> InstalledModule? {
        installed.first { $0.id == id }
    }

    // MARK: - Установленные

    func scan() {
        opened.removeAll()
        var list: [InstalledModule] = []
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.pathExtension == "db" {
            guard let db = try? SQLiteDB(path: f.path, readOnly: true) else { continue }
            let raw = db.query("SELECT value FROM meta WHERE key = 'json'") { $0.text(0) }
            guard let s = raw.first,
                  let data = s.data(using: .utf8),
                  let j = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let id = j["id"] as? String else { continue }
            let list2 = (j["bookList"] as? [[String: Any]]) ?? []
            let books = list2.map { b in
                ModuleBook(
                    id: b["id"] as? String ?? "",
                    name: b["name"] as? String ?? "",
                    short: b["short"] as? String ?? "",
                    chapters: b["chapters"] as? Int ?? 0,
                    native: b["nname"] as? String ?? ""
                )
            }
            let name = j["name"] as? String ?? id
            list.append(InstalledModule(
                id: id,
                name: name,
                title: j["title"] as? String ?? name,
                language: j["language"] as? String ?? "ru",
                type: j["type"] as? String ?? "bible",
                path: f.path,
                books: books,
                online: j["online"] != nil,
                dictionaryKind: j["dictionaryKind"] as? String ?? "words",
                strongs: ((j["features"] as? [String: Any])?["strongs"] as? Bool) == true,
                author: j["author"] as? String ?? "",
                license: j["license"] as? String ?? "",
                source: j["source"] as? String ?? "",
                // Вульгата с подстрочником — тоже подстрочник: в читалке столбики «значение / латинское слово / начальная форма»
                interlinear: ((j["features"] as? [String: Any])?["interlinear"] as? Bool) == true || id == Self.vulgIL,
                helper: ((j["features"] as? [String: Any])?["helper"] as? Bool) == true,
                catalogVersion: j["catalogVersion"].map { "\($0)" },
                chapterWord: j["chapterWord"] as? String ?? "",
                psalmWord: j["psalmWord"] as? String ?? "",
                about: j["description"] as? String ?? "",
                version: j["version"].map { "\($0)" } ?? ""
            ))
        }
        // подстрочники: Винокуров — главный, синодальный — вторым (по названию «Подстрочник» шёл бы первым)
        func sortName(_ m: InstalledModule) -> String {
            switch m.id {
            case "vin-interlinear": return "Подстрочник 1"
            case "rst-interlinear": return "Подстрочник 2"
            default: return m.name
            }
        }
        allInstalled = list.sorted {
            let a = $0.language == "ru" ? 0 : 1
            let b = $1.language == "ru" ? 0 : 1
            return a != b ? a < b : sortName($0) < sortName($1)
        }
    }

    /// Один раз: поисковый указатель переводов, где в курсиве стоят слова с номерами Стронга (RST+: ‹{во|G1223}›),
    /// был построен с номерами внутри текста — «во G1223 избежание»: поиск слов подряд их не находил. Перестраиваем
    func fixItalicStrongsIndex() async {
        let key = "ftsFix.italicStrongs"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let paths = bibles.filter { !$0.online }.map(\.path)
        await Task.detached(priority: .utility) {
            for p in paths {
                guard let db = try? SQLiteDB(path: p, readOnly: false) else { continue }
                let hit = db.query("SELECT 1 FROM verses WHERE text LIKE '%‹{%' LIMIT 1") { $0.int(0) }
                guard !hit.isEmpty else { continue }
                let rows = db.query("SELECT id, text FROM verses") { [$0.int(0), Markup.plain($0.text(1))] as [Any] }
                do {
                    try db.exec("BEGIN; DROP TABLE IF EXISTS verses_fts; CREATE VIRTUAL TABLE verses_fts USING fts5(plain, content='', tokenize='unicode61 remove_diacritics 2');")
                    try db.insert("INSERT INTO verses_fts(rowid, plain) VALUES (?, ?)", rows)
                    try db.exec("COMMIT;")
                } catch {
                    try? db.exec("ROLLBACK;")
                }
            }
        }.value
        opened.removeAll()
        UserDefaults.standard.set(true, forKey: key)
    }

    func db(_ id: String) -> SQLiteDB? {
        if let d = opened[id] { return d }
        guard let m = module(id), let d = try? SQLiteDB(path: m.path, readOnly: true) else { return nil }
        opened[id] = d
        return d
    }

    /// Подстрочник к Вульгате: слова записаны «форма|лемма|значение» через пробел (пробелы в значении — «_»)
    static let vulgIL = "vulg-interlinear"

    /// Стих Вульгаты с подстрочником — в разметку остальных подстрочников: {значение||лемма|латинское слово}.
    /// Тогда читалка показывает его столбиками с переключателями «Перевод / Оригинал / Лемма», а копирование —
    /// значения по-русски, как у подстрочника Винокурова
    static func vulgMarkup(_ raw: String) -> String {
        guard !raw.contains("{") else { return raw }
        return raw.split(separator: " ").map { cell -> String in
            let p = cell.split(separator: "|", omittingEmptySubsequences: false).map { String($0).replacingOccurrences(of: "}", with: "") }
            let form = p[0]
            let lemma = p.count > 1 ? p[1].replacingOccurrences(of: " ", with: "") : ""
            let gloss = (p.count > 2 ? p[2] : "").replacingOccurrences(of: "_", with: " ").trimmingCharacters(in: .whitespaces)
            guard !form.isEmpty else { return String(cell) }
            return "{\(gloss.isEmpty ? "·" : gloss)||\(lemma)|\(form)}"
        }.joined(separator: " ")
    }

    private func ilText(_ module: String, _ raw: String) -> String {
        module == Self.vulgIL ? Self.vulgMarkup(raw) : raw
    }

    func verses(module: String, book: String, chapter: Int) -> [Verse] {
        guard let d = db(module) else { return [] }
        return d.query("SELECT verse, text FROM verses WHERE book = ? AND chapter = ? ORDER BY verse", [book, chapter]) {
            Verse(num: $0.int(0), text: self.ilText(module, $0.text(1)))
        }
    }

    /// Вся книга одним проходом — для сплошного текста книги: номера стихов по главам и стихи, перед которыми заголовок
    /// раздела (сам текст глав читается, когда до них доходит прокрутка)
    func bookLayout(module: String, book: String) -> (verses: [Int: [Int]], headed: [Int: Set<Int>]) {
        guard let d = db(module) else { return ([:], [:]) }
        var verses: [Int: [Int]] = [:]
        for (c, v) in d.query("SELECT chapter, verse FROM verses WHERE book = ? ORDER BY chapter, verse", [book], { ($0.int(0), $0.int(1)) }) {
            verses[c, default: []].append(v)
        }
        var headed: [Int: Set<Int>] = [:]
        for (c, v) in d.query("SELECT chapter, verse FROM headings WHERE book = ?", [book], { ($0.int(0), $0.int(1)) }) {
            headed[c, default: []].insert(v)
        }
        return (verses, headed)
    }

    func headings(module: String, book: String, chapter: Int) -> [Int: String] {
        guard let d = db(module) else { return [:] }
        var out: [Int: String] = [:]
        for (v, t) in d.query("SELECT verse, text FROM headings WHERE book = ? AND chapter = ?", [book, chapter], { ($0.int(0), $0.text(1)) }) {
            out[v] = t
        }
        return out
    }

    /// Текст стиха с разметкой слов
    func verseRaw(module: String, book: String, chapter: Int, verse: Int) -> String? {
        guard let d = db(module) else { return nil }
        return d.query("SELECT text FROM verses WHERE book = ? AND chapter = ? AND verse = ?", [book, chapter, verse]) { $0.text(0) }.first
            .map { self.ilText(module, $0) }
    }

    func verseText(module: String, book: String, chapter: Int, verse: Int) -> String? {
        guard let d = db(module) else { return nil }
        let rows = d.query("SELECT text FROM verses WHERE book = ? AND chapter = ? AND verse = ?", [book, chapter, verse]) { $0.text(0) }
        return rows.first.map { Markup.plain(self.ilText(module, $0)) }
    }

    /// Импорт модуля из файла (.json или .json.gz в формате aob-module)
    func importFile(_ url: URL) async -> String? {
        let ok = url.startAccessingSecurityScopedResource()
        defer { if ok { url.stopAccessingSecurityScopedResource() } }
        let dir = self.dir
        let fileName = url.lastPathComponent
        // файл читается не на главном потоке: большой модуль иначе подвешивал бы экран
        let result: String? = await Task.detached(priority: .userInitiated) { () -> String? in
            guard let data = try? Data(contentsOf: url) else { return "Не удалось прочитать файл." }
            do {
                var raw = (data.count > 2 && data[0] == 0x1f && data[1] == 0x8b) ? try Gzip.decode(data) : data
                let any = try JSONSerialization.jsonObject(with: raw)
                // не родной формат — массив книг, плоский список стихов, словарь Стронга, список слов: приводим к aob-module
                if (any as? [String: Any])?["format"] as? String != "aob-module" {
                    let m = try ModuleImport.normalize(any, fileName: fileName)
                    raw = try JSONSerialization.data(withJSONObject: m)
                }
                guard let j = (try JSONSerialization.jsonObject(with: raw)) as? [String: Any],
                      j["format"] as? String == "aob-module", let id = j["id"] as? String,
                      id.range(of: "^[A-Za-z0-9-]+$", options: .regularExpression) != nil else {
                    return "Это не модуль Колоса (нужен файл формата aob-module)."
                }
                try ModuleConverter.convert(json: raw, to: dir.appendingPathComponent("\(id).db"), catalogVersion: "")
                return nil
            } catch let e as ImportError {
                return e.message
            } catch {
                return "Не удалось установить модуль из файла."
            }
        }.value
        if result == nil { scan() }
        return result
    }

    /// Модули, вложенные в сборку: папка `BundledModules` внутри приложения (`<id>.json.gz` или `<id>.json`, формат aob-module).
    /// В репозитории таких файлов нет — их кладут в .ipa локально (словарь Дворецкого — по разрешению). Ставятся при запуске;
    /// у каждого запоминается подпись файла: той же версии заново не ставим — и модуль, удалённый человеком, не возвращается
    func installBundled() async {
        guard let folder = Bundle.main.url(forResource: "BundledModules", withExtension: nil) else { return }
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        let ud = UserDefaults.standard
        for f in files {
            let name = f.lastPathComponent
            guard name.hasSuffix(".json.gz") || name.hasSuffix(".json") else { continue }
            let id = name.replacingOccurrences(of: ".json.gz", with: "").replacingOccurrences(of: ".json", with: "")
            guard id.range(of: "^[A-Za-z0-9-]+$", options: .regularExpression) != nil else { continue }
            let size = (try? f.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let sig = "\(name):\(size)"
            if ud.string(forKey: "bundledModule.\(id)") == sig { continue }
            busy[id] = "Подготовка…"
            let target = dir.appendingPathComponent("\(id).db")
            opened[id] = nil
            let ok: Bool = await Task.detached(priority: .utility) { () -> Bool in
                do {
                    let data = try Data(contentsOf: f)
                    let raw = (data.count > 2 && data[0] == 0x1f && data[1] == 0x8b) ? try Gzip.decode(data) : data
                    try ModuleConverter.convert(json: raw, to: target, catalogVersion: "")
                    return true
                } catch {
                    return false
                }
            }.value
            busy[id] = nil
            if ok {
                ud.set(sig, forKey: "bundledModule.\(id)")
                scan()
            }
        }
    }

    /// Удалить модуль. Из списка — сразу (строка плавно уезжает), файл — в фоне: раньше файл удалялся при нажатии,
    /// а потом заново перечитывались все модули (scan) — список на секунду замирал и соседние строки прыгали рывком
    func remove(_ id: String) {
        opened[id] = nil
        let m = allInstalled.first { $0.id == id }
        allInstalled.removeAll { $0.id == id }
        if disabled.remove(id) != nil { saveDisabled() }
        if UserDefaults.standard.string(forKey: "primaryModule") == id { UserDefaults.standard.removeObject(forKey: "primaryModule") }
        if let m {
            SearchIndex.forget(path: m.path) // индекс удалённого перевода больше не держим в памяти
            // переименование мгновенное: если модуль сразу скачают заново, фоновое удаление новый файл не заденет
            let trash = m.path + ".removed-\(UUID().uuidString)"
            let path = (try? FileManager.default.moveItem(atPath: m.path, toPath: trash)) != nil ? trash : m.path
            Task.detached(priority: .utility) { try? FileManager.default.removeItem(atPath: path) }
        }
    }

    // MARK: - Каталог и установка

    private let bases = ["https://aobible.app/", "https://dubossarets-wq.github.io/ao-bible/"]

    private func fetch(_ path: String) async throws -> Data {
        var lastError: Error = ConvertError.format
        for base in bases {
            guard let url = URL(string: base + path) else { continue }
            var req = URLRequest(url: url)
            req.cachePolicy = .reloadIgnoringLocalCacheData
            req.timeoutInterval = 60
            do {
                let (data, resp) = try await URLSession.shared.data(for: req)
                if let http = resp as? HTTPURLResponse, http.statusCode == 200 {
                    return data
                }
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    /// Файл по полному адресу (переводы helloao)
    private func fetchAbsolute(_ address: String) async throws -> Data {
        guard let url = URL(string: address) else { throw ConvertError.format }
        var req = URLRequest(url: url)
        req.timeoutInterval = 120
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else { throw ConvertError.format }
        return data
    }

    /// Свой каталог (файл aob-catalog по адресу); пусто — встроенный
    var catalogSource: String { UserDefaults.standard.string(forKey: "catalogSource") ?? "" }

    func setCatalogSource(_ address: String) {
        let s = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { UserDefaults.standard.removeObject(forKey: "catalogSource") } else { UserDefaults.standard.set(s, forKey: "catalogSource") }
        catalog = []
        objectWillChange.send()
    }

    /// Каталог по своему адресу: адреса файлов в нём — относительно самого каталога
    private func loadCustomCatalog(_ address: String) async throws {
        guard let base = URL(string: address) else { throw ConvertError.format }
        let data = try await fetchAbsolute(address)
        guard let j = (try JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = j["modules"] as? [[String: Any]] else { throw ConvertError.format }
        catalog = list.map { m in
            var x = m
            for k in ["url", "urlGz"] {
                if let rel = m[k] as? String, let u = URL(string: rel, relativeTo: base)?.absoluteString { x[k] = u }
            }
            return CatalogEntry(json: x)
        }
    }

    func loadCatalog() async {
        catalogLoading = true
        catalogError = nil
        defer { catalogLoading = false }
        if !catalogSource.isEmpty {
            do {
                try await loadCustomCatalog(catalogSource)
            } catch {
                catalog = []
                catalogError = String(localized: "Не удалось загрузить каталог. Проверьте интернет.")
            }
            return
        }
        do {
            let data = try await fetch("modules/catalog.json")
            guard let j = (try JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let list = j["modules"] as? [[String: Any]] else { throw ConvertError.format }
            var all = list.map { CatalogEntry(json: $0) }
            // переводы bible.helloao.org и API.Bible — отдельным файлом; не открылся — без них
            if let more = try? await fetch("modules/catalog-more.json"),
               let mj = (try? JSONSerialization.jsonObject(with: more)) as? [String: Any],
               let ml = mj["modules"] as? [[String: Any]] {
                all += ml.map { CatalogEntry(json: $0) }
            }
            var names: [String: String] = [:]
            for e in all {
                if let n = e.languageEnglish, !n.isEmpty, names[e.language] == nil { names[e.language] = n }
            }
            catalogLangNames = names
            catalog = all
        } catch {
            catalogError = "Не удалось загрузить каталог. Проверьте интернет."
        }
    }

    func install(_ e: CatalogEntry) async {
        guard busy[e.id] == nil else { return } // уже ставится (старт и «Скачать» вместе) — второй раз не нужно
        busy[e.id] = "Загрузка…"
        defer { busy[e.id] = nil }
        do {
            let gz = e.urlGz != nil
            guard let path = e.urlGz ?? e.url else { return }
            // перевод helloao — полный адрес на их сайте; остальное — относительно modules/ нашего сайта
            let data = path.hasPrefix("https://") ? try await fetchAbsolute(path) : try await fetch("modules/" + path)
            busy[e.id] = "Подготовка…"
            let id = e.id
            let version = e.version
            let target = dir.appendingPathComponent("\(id).db")
            let helloao = e.isHelloao ? e.json : nil
            let online = e.isOnline ? e.json : nil
            opened[id] = nil
            try await Task.detached(priority: .userInitiated) {
                var raw = gz ? try Gzip.decode(data) : data
                if let entry = helloao {
                    guard let j = (try JSONSerialization.jsonObject(with: raw)) as? [String: Any] else { throw ConvertError.format }
                    raw = try JSONSerialization.data(withJSONObject: Helloao.module(from: j, entry: entry))
                } else if let entry = online {
                    guard let j = (try JSONSerialization.jsonObject(with: raw)) as? [String: Any] else { throw ConvertError.format }
                    raw = try JSONSerialization.data(withJSONObject: ApiBible.module(entry: entry, books: j))
                }
                try ModuleConverter.convert(json: raw, to: target, catalogVersion: version)
            }.value
            if disabled.remove(id) != nil { saveDisabled() } // поставили заново — включён
            SearchIndex.forget(path: target.path) // заменили файл — поиск не должен идти по старой копии
            scan()
        } catch {
            catalogError = "Не удалось установить «\(e.name)»."
        }
    }
}

/// Когда последний раз работали с модулем (скачали, обновили, открыли в окне): в выборе перевода такие — первыми в «Остальных».
/// Фоновые установки (стартовый набор, докачка для подстрочника) не считаются
enum ModuleRecency {
    private static let key = "moduleRecent"

    static func touch(_ id: String) {
        var d = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        d[id] = Date().timeIntervalSince1970
        UserDefaults.standard.set(d, forKey: key)
    }

    static func all() -> [String: Double] {
        UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
    }
}

// MARK: - gzip

enum Gzip {
    /// Распаковка .gz: заголовок снимаем сами, дальше — системный deflate
    static func decode(_ data: Data) throws -> Data {
        let b = [UInt8](data)
        guard b.count > 18, b[0] == 0x1f, b[1] == 0x8b else { throw ConvertError.format }
        let flags = b[3]
        var pos = 10
        if flags & 4 != 0 {
            let xlen = Int(b[pos]) | (Int(b[pos + 1]) << 8)
            pos += 2 + xlen
        }
        if flags & 8 != 0 {
            while pos < b.count && b[pos] != 0 { pos += 1 }
            pos += 1
        }
        if flags & 16 != 0 {
            while pos < b.count && b[pos] != 0 { pos += 1 }
            pos += 1
        }
        if flags & 2 != 0 { pos += 2 }
        guard pos < b.count - 8 else { throw ConvertError.format }
        let body = Data(b[pos..<(b.count - 8)]) as NSData
        let out = try body.decompressed(using: .zlib)
        return out as Data
    }
}

// MARK: - JSON модуля → SQLite (тот же формат, что у Flutter-версии)

enum ModuleConverter {
    static let studyTypes: Set<String> = ["dictionary", "commentary", "crossrefs", "illustrations"]

    static func convert(json: Data, to target: URL, catalogVersion: String) throws {
        guard let j = (try JSONSerialization.jsonObject(with: json)) as? [String: Any] else { throw ConvertError.format }
        let type = j["type"] as? String ?? "bible"
        let tmp = target.appendingPathExtension("part")
        try? FileManager.default.removeItem(at: tmp)

        do {
            let db = try SQLiteDB(path: tmp.path, readOnly: false)
            try db.exec("PRAGMA journal_mode = OFF; PRAGMA synchronous = OFF; BEGIN;")
            try db.exec("CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT)")

            var meta = j
            for k in ["books", "entries", "refs", "places", "wordIndex", "chapters"] {
                meta.removeValue(forKey: k)
            }
            if !catalogVersion.isEmpty { meta["catalogVersion"] = catalogVersion }

            if type == "bible" {
                guard let books = j["books"] as? [[String: Any]] else { throw ConvertError.format }
                meta["bookList"] = books.map { b -> [String: Any] in
                    [
                        "id": b["id"] ?? "",
                        "name": b["name"] ?? "",
                        "short": b["short"] ?? "",
                        "chapters": (b["chapters"] as? [Any])?.count ?? 0,
                        "nname": b["nname"] ?? "",
                    ]
                }
                try buildBible(db, books)
            } else if studyTypes.contains(type) {
                try buildStudy(db, j, type)
            } else if type == "maps", let places = j["places"] as? [[String: Any]] {
                try buildPlaces(db, places)
            } else {
                // прочие типы (карты, иллюстрации) — исходный JSON целиком, разберём по мере переноса
                try db.exec("CREATE TABLE payload(json TEXT)")
                try db.insert("INSERT INTO payload VALUES (?)", [[jsonString(j) ?? "{}"]])
            }

            let metaData = try JSONSerialization.data(withJSONObject: meta)
            try db.insert("INSERT INTO meta VALUES (?, ?)", [["json", String(data: metaData, encoding: .utf8) ?? "{}"]])
            try db.exec("COMMIT")
        }

        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: tmp, to: target)
    }

    /// «Места»: таблицы с индексами по названию и по стиху (те же, что у Flutter-версии)
    private static func buildPlaces(_ db: SQLiteDB, _ places: [[String: Any]]) throws {
        try db.exec("""
            CREATE TABLE places(id TEXT PRIMARY KEY, ord INTEGER, name TEXT, name_norm TEXT, lat REAL, lng REAL, type TEXT,
              confidence INTEGER, modern TEXT, descr TEXT, stems TEXT, refs TEXT);
            CREATE TABLE place_refs(ref TEXT NOT NULL, place_id TEXT NOT NULL);
        """)
        var prow: [[Any]] = []
        var rrow: [[Any]] = []
        for (i, p) in places.enumerated() {
            guard let id = p["id"] as? String else { continue }
            let name = p["name"] as? String ?? id
            let refs = (p["refs"] as? [String]) ?? []
            let lat = (p["lat"] as? NSNumber)?.doubleValue ?? 0
            let lng = (p["lng"] as? NSNumber)?.doubleValue ?? 0
            let conf = (p["confidence"] as? NSNumber)?.intValue ?? 0
            let stems = jsonString((p["stems"] as? [String]) ?? []) ?? "[]"
            prow.append([id, i, name, name.lowercased().replacingOccurrences(of: "ё", with: "е"), "\(lat)", "\(lng)", p["type"] as? String ?? "", conf, p["modern"] as? String ?? "", p["description"] as? String ?? "", stems, jsonString(refs) ?? "[]"])
            for r in refs { rrow.append([r, id]) }
        }
        try db.insert("INSERT OR REPLACE INTO places VALUES (?,?,?,?,CAST(? AS REAL),CAST(? AS REAL),?,?,?,?,?,?)", prow)
        try db.insert("INSERT INTO place_refs VALUES (?,?)", rrow)
        try db.exec("CREATE INDEX place_refs_ref ON place_refs(ref); CREATE INDEX places_name ON places(name_norm);")
    }

    private static func jsonString(_ x: Any) -> String? {
        guard JSONSerialization.isValidJSONObject(x), let d = try? JSONSerialization.data(withJSONObject: x) else { return nil }
        return String(data: d, encoding: .utf8)
    }

    /// Ключ «Gen.1.1», «Josh.14.1-5» → (книга, глава, первый стих)
    private static func osisStart(_ key: String) -> (String, Int, Int)? {
        guard let head = key.split(separator: "-").first else { return nil }
        let a = head.split(separator: ".").map(String.init)
        guard a.count >= 2, let c = Int(a[1]) else { return nil }
        let v = a.count > 2 ? Int(a[2]) : 1
        guard let vv = v else { return nil }
        return (a[0], c, vv)
    }

    private static func buildBible(_ db: SQLiteDB, _ books: [[String: Any]]) throws {
        try db.exec("""
            CREATE TABLE verses(id INTEGER PRIMARY KEY, book TEXT NOT NULL, chapter INTEGER NOT NULL, verse INTEGER NOT NULL, text TEXT NOT NULL);
            CREATE TABLE headings(book TEXT, chapter INTEGER, verse INTEGER, text TEXT);
            CREATE TABLE xrefs(book TEXT, chapter INTEGER, verse INTEGER, refs TEXT);
        """)
        let hasFTS = (try? db.exec("CREATE VIRTUAL TABLE verses_fts USING fts5(plain, content='', tokenize='unicode61 remove_diacritics 2')")) != nil

        var vrows: [[Any]] = []
        var frows: [[Any]] = []
        var hrows: [[Any]] = []
        var xrows: [[Any]] = []
        var id = 0
        for b in books {
            let bid = b["id"] as? String ?? ""
            let chapters = b["chapters"] as? [[Any]] ?? []
            for (ci, ch) in chapters.enumerated() {
                for (vi, v) in ch.enumerated() {
                    guard let raw = v as? String, !raw.isEmpty else { continue }
                    id += 1
                    vrows.append([id, bid, ci + 1, vi + 1, raw])
                    frows.append([id, Markup.plain(raw)])
                }
            }
            if let h = b["headings"] as? [String: Any] {
                for (k, t) in h {
                    let p = k.split(separator: ":")
                    if p.count == 2, let c = Int(p[0]), let v = Int(p[1]), let txt = t as? String {
                        hrows.append([bid, c, v, txt])
                    }
                }
            }
            if let x = b["xrefs"] as? [String: Any] {
                for (k, refs) in x {
                    let p = k.split(separator: ":")
                    if p.count == 2, let c = Int(p[0]), let v = Int(p[1]), let s = jsonString(refs) {
                        xrows.append([bid, c, v, s])
                    }
                }
            }
        }
        try db.insert("INSERT INTO verses VALUES (?, ?, ?, ?, ?)", vrows)
        if hasFTS { try db.insert("INSERT INTO verses_fts(rowid, plain) VALUES (?, ?)", frows) }
        try db.insert("INSERT INTO headings VALUES (?, ?, ?, ?)", hrows)
        try db.insert("INSERT INTO xrefs VALUES (?, ?, ?, ?)", xrows)
        try db.exec("CREATE INDEX verses_ref ON verses(book, chapter, verse); CREATE INDEX headings_ref ON headings(book, chapter, verse);")
    }

    /// Словари, комментарии и параллельные места: те же таблицы, что у Flutter-версии
    private static func buildStudy(_ db: SQLiteDB, _ j: [String: Any], _ type: String) throws {
        try db.exec("CREATE TABLE st_ready(v INTEGER); INSERT INTO st_ready VALUES (1);")
        let entries = j["entries"] as? [String: Any] ?? [:]
        switch type {
        case "dictionary":
            try db.exec("CREATE TABLE dict(key TEXT PRIMARY KEY, word TEXT, json TEXT) WITHOUT ROWID")
            var rows: [[Any]] = []
            for (k, e) in entries {
                guard let m = e as? [String: Any], let s = jsonString(m) else { continue }
                let word = (m["word"] as? String) ?? (m["lemma"] as? String) ?? k
                rows.append([k, word, s])
            }
            try db.insert("INSERT OR REPLACE INTO dict VALUES (?, ?, ?)", rows)
            if let wi = j["wordIndex"] as? [String: Any] {
                try db.exec("CREATE TABLE windex(word TEXT PRIMARY KEY, json TEXT) WITHOUT ROWID")
                var wrows: [[Any]] = []
                for (k, v) in wi {
                    if let s = jsonString(v) { wrows.append([k, s]) }
                }
                try db.insert("INSERT OR REPLACE INTO windex VALUES (?, ?)", wrows)
            }
        case "commentary":
            try db.exec("CREATE TABLE comm(book TEXT, chapter INTEGER, verse INTEGER, key TEXT, title TEXT, text TEXT)")
            var rows: [[Any]] = []
            for (k, e) in entries {
                guard let p = osisStart(k) else { continue }
                var title = ""
                var text = ""
                if let m = e as? [String: Any] {
                    title = "\(m["title"] ?? "")"
                    text = "\(m["text"] ?? "")"
                } else {
                    text = "\(e)"
                }
                rows.append([p.0, p.1, p.2, k, title, text])
            }
            try db.insert("INSERT INTO comm VALUES (?, ?, ?, ?, ?, ?)", rows)
            try db.exec("CREATE INDEX comm_ref ON comm(book, chapter, verse)")
        case "illustrations":
            try db.exec("CREATE TABLE illus(book TEXT, chapter INTEGER, verse INTEGER, json TEXT)")
            var rows: [[Any]] = []
            for (k, v) in entries {
                guard let p = osisStart(k), let s = jsonString(v) else { continue }
                rows.append([p.0, p.1, p.2, s])
            }
            try db.insert("INSERT INTO illus VALUES (?, ?, ?, ?)", rows)
            try db.exec("CREATE INDEX illus_ref ON illus(book, chapter, verse)")
        default:
            // параллельные места
            try db.exec("CREATE TABLE xr(book TEXT, chapter INTEGER, verse INTEGER, n INTEGER, refs TEXT)")
            var rows: [[Any]] = []
            for (k, v) in (j["refs"] as? [String: Any] ?? [:]) {
                guard let p = osisStart(k), let list = v as? [Any], let s = jsonString(list) else { continue }
                rows.append([p.0, p.1, p.2, list.count, s])
            }
            try db.insert("INSERT INTO xr VALUES (?, ?, ?, ?, ?)", rows)
            try db.exec("CREATE INDEX xr_ref ON xr(book, chapter, verse)")
        }
    }
}

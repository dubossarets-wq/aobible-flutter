import Foundation
import SwiftUI

/// Цвета выделения (оттенки Okabe–Ito, как в веб-версии и во Flutter): id «1»…«6»
struct HlColor: Identifiable {
    let id: String
    let name: String
    let color: Color
}

let hlColors: [HlColor] = [
    HlColor(id: "1", name: "Жёлтый", color: Color(hex: 0xf3d36b)),
    HlColor(id: "2", name: "Голубой", color: Color(hex: 0x7fc4ec)),
    HlColor(id: "3", name: "Зелёный", color: Color(hex: 0x7ccfa4)),
    HlColor(id: "4", name: "Оранжевый", color: Color(hex: 0xf2a65a)),
    HlColor(id: "5", name: "Розовый", color: Color(hex: 0xe79ac0)),
    HlColor(id: "6", name: "Сиреневый", color: Color(hex: 0xb7a3e3)),
]

func hlColor(_ id: String?) -> HlColor? {
    hlColors.first { $0.id == id }
}

extension HlColor {
    /// Заливка выделенного слова: на светлых темах плотнее (тёмный текст читается на пастельном фоне), на тёмных — глуше
    /// (светлый текст не тонет в ярком пятне); так слово видно и читается на всех темах
    func wordFill(dark: Bool) -> Color { color.opacity(dark ? 0.42 : 0.62) }
}

/// Слова в тексте стиха: ключ «слово#n» — n-е по счёту такое слово в стихе (одно и то же слово может стоять несколько раз)
enum WordKey {
    private static let re = try! NSRegularExpression(pattern: "[\\p{L}\\p{M}]+(?:[-’'][\\p{L}\\p{M}]+)*")

    /// Слово для сравнения: строчными, у иврита — без знаков кантилляции и метега (в подстрочнике и в тексте они могут различаться)
    static func norm(_ w: String) -> String {
        let keep = w.lowercased().unicodeScalars.filter { !((0x0591...0x05AF).contains($0.value) || $0.value == 0x05BD || $0.value == 0x05BF) }
        var v = String.UnicodeScalarView()
        v.append(contentsOf: keep)
        return String(v)
    }

    /// Места слов в строке
    static func ranges(_ s: String) -> [NSRange] {
        re.matches(in: s, range: NSRange(location: 0, length: (s as NSString).length)).map(\.range)
    }

    /// Слова строки в порядке следования
    static func words(_ s: String) -> [String] {
        let ns = s as NSString
        return ranges(s).map { norm(ns.substring(with: $0)) }
    }

    /// Ключи слов строки; occ — сколько раз такие слова уже встретились раньше в стихе (изменяется)
    static func keys(_ s: String, occ: inout [String: Int]) -> [String] {
        words(s).map { w in
            let n = occ[w, default: 0]
            occ[w] = n + 1
            return "\(w)#\(n)"
        }
    }

    /// Номера Стронга одного слова в разных словарях: у одного глагола бывают разные номера для разных форм
    /// (ἰδών — у Винокурова G3708 «ὁράω», в RST+ G1492 «εἴδω»; εἶπεν — G2036 / G3004). Сводим их к одному
    private static let strongSame: [String: String] = {
        let groups: [[String]] = [
            ["G3708", "G1492", "G3700"],                  // видеть
            ["G3004", "G2036", "G2046", "G4483"],         // говорить, сказать
            ["G2068", "G5315"],                           // есть
            ["G1510", "G2258", "G5600", "G2071", "G1511", "G1488", "G1526", "G2070", "G2075", "G2468", "G5607", "G2252", "G2277"], // быть
        ]
        var m: [String: String] = [:]
        for g in groups where g.count > 1 { for s in g { m[s] = g[0] } }
        return m
    }()

    static func strongGroup(_ s: String) -> String {
        let n = Align.strongNum(s)
        return strongSame[n] ?? n
    }

    /// Ключи по номерам Стронга для каждого слова стиха: «номер#n/всего» — n-е по счёту слово с этим номером из всех
    /// таких в стихе. По ним выделенное в подстрочнике слово находится в переводе с номерами (RST+), даже когда
    /// слово перевода другое («Увидевший» у Винокурова — «Увидев» в Синодальном)
    static func strongKeys(_ tokens: [[String]]) -> [[String]] {
        let groups = tokens.map { st in Array(Set(st.filter { !$0.isEmpty }.map(strongGroup))).sorted() }
        var total: [String: Int] = [:]
        for g in groups { for s in g { total[s, default: 0] += 1 } }
        var occ: [String: Int] = [:]
        return groups.map { g in
            g.map { s in
                let n = occ[s, default: 0]
                occ[s] = n + 1
                return "\(s)#\(n)/\(total[s] ?? 0)"
            }
        }
    }
}

/// Слово подстрочника, выделенное цветом или жирным. Выделяется и в окне подстрочника, и в тексте стиха
struct WordMark: Codable, Hashable, Identifiable {
    var id: String          // «книга.глава.стих|источник|номер слова»
    var book: String
    var chapter: Int
    var verse: Int
    var src: String         // вкладка подстрочника: vin, syn, lxx, vulg
    var index: Int
    var word: String        // слово оригинала
    var gloss: String       // перевод / значение
    var style: String       // номер цвета (как у стихов) или «bold»
    var texts: [String] = [] // какие слова текста стиха подсвечены (ключи «слово#n»)
    /// номер Стронга слова («G1492#0/1»): по нему слово находится в переводе с номерами (RST+), когда само слово перевода другое
    var strongKeys: [String]? = nil
    var at: Double = Date().timeIntervalSince1970 * 1000

    static func id(_ book: String, _ chapter: Int, _ verse: Int, _ src: String, _ index: Int) -> String {
        "\(book).\(chapter).\(verse)|\(src)|\(index)"
    }
}

/// Слово в заметках (раздел «Слова»)
struct WordNote: Codable, Hashable, Identifiable {
    var id: String = UUID().uuidString
    var book: String
    var chapter: Int
    var verse: Int
    var word: String
    var gloss: String
    var strongs: String = ""
    var src: String = ""
    /// перевод (модуль), в котором читали, когда добавили слово: «в Библию» открывает это место в нём
    var mod: String = ""
    var at: Double = Date().timeIntervalSince1970 * 1000

    init(book: String, chapter: Int, verse: Int, word: String, gloss: String, strongs: String = "", src: String = "", mod: String = "") {
        self.book = book
        self.chapter = chapter
        self.verse = verse
        self.word = word
        self.gloss = gloss
        self.strongs = strongs
        self.src = src
        self.mod = mod
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        book = try c.decode(String.self, forKey: .book)
        chapter = try c.decode(Int.self, forKey: .chapter)
        verse = try c.decode(Int.self, forKey: .verse)
        word = try c.decode(String.self, forKey: .word)
        gloss = try c.decodeIfPresent(String.self, forKey: .gloss) ?? ""
        strongs = try c.decodeIfPresent(String.self, forKey: .strongs) ?? ""
        src = try c.decodeIfPresent(String.self, forKey: .src) ?? ""
        mod = try c.decodeIfPresent(String.self, forKey: .mod) ?? ""
        at = try c.decodeIfPresent(Double.self, forKey: .at) ?? Date().timeIntervalSince1970 * 1000
    }
}

/// Часть стиха: номера слов от и до
struct Part: Codable, Hashable {
    var from: Int
    var to: Int
}

/// Закладка или любимый стих: {book, chapter, verse, text, at}
struct MarkItem: Codable, Identifiable, Hashable {
    var book: String
    var chapter: Int
    var verse: Int
    var text: String
    var at: Double
    var part: Part?
    var id: String { "\(book).\(chapter).\(verse)" }

    init(book: String, chapter: Int, verse: Int, text: String, part: Part? = nil) {
        self.part = part
        self.book = book
        self.chapter = chapter
        self.verse = verse
        self.text = text
        self.at = Date().timeIntervalSince1970 * 1000
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        book = try c.decodeIfPresent(String.self, forKey: .book) ?? ""
        chapter = try c.decodeIfPresent(Int.self, forKey: .chapter) ?? 1
        verse = try c.decodeIfPresent(Int.self, forKey: .verse) ?? 1
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        at = try c.decodeIfPresent(Double.self, forKey: .at) ?? 0
        part = try? c.decodeIfPresent(Part.self, forKey: .part)
    }
}

/// Заметка: {text, label, at, updated}
struct NoteEntry: Codable, Hashable {
    var text: String
    var label: String?
    var at: Double?
    var updated: Double?

    init(text: String) {
        self.text = text
        let now = Date().timeIntervalSince1970 * 1000
        at = now
        updated = now
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        label = try c.decodeIfPresent(String.self, forKey: .label)
        at = try c.decodeIfPresent(Double.self, forKey: .at)
        updated = try c.decodeIfPresent(Double.self, forKey: .updated)
    }
}

/// Подборка: {id, name, at, items:[{book, chapter, verse, text, at}]}
struct VerseCollection: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var at: Double
    var items: [MarkItem]

    init(id: String, name: String, items: [MarkItem] = []) {
        self.id = id
        self.name = name
        self.at = Date().timeIntervalSince1970 * 1000
        self.items = items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        at = try c.decodeIfPresent(Double.self, forKey: .at) ?? 0
        items = (try? c.decodeIfPresent([MarkItem].self, forKey: .items)) ?? []
    }
}

struct MarksData: Codable {
    var bookmarks: [MarkItem] = []
    var favorites: [MarkItem] = []
    var notes: [String: NoteEntry] = [:]
    var highlights: [String: String] = [:]
    var highlightLabels: [String: String] = [:]
    var collections: [VerseCollection] = []
    var wordMarks: [String: WordMark] = [:]
    var wordNotes: [WordNote] = []

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        bookmarks = (try? c.decodeIfPresent([MarkItem].self, forKey: .bookmarks)) ?? []
        favorites = (try? c.decodeIfPresent([MarkItem].self, forKey: .favorites)) ?? []
        notes = (try? c.decodeIfPresent([String: NoteEntry].self, forKey: .notes)) ?? [:]
        highlights = (try? c.decodeIfPresent([String: String].self, forKey: .highlights)) ?? [:]
        highlightLabels = (try? c.decodeIfPresent([String: String].self, forKey: .highlightLabels)) ?? [:]
        collections = (try? c.decodeIfPresent([VerseCollection].self, forKey: .collections)) ?? []
        wordMarks = (try? c.decodeIfPresent([String: WordMark].self, forKey: .wordMarks)) ?? [:]
        wordNotes = (try? c.decodeIfPresent([WordNote].self, forKey: .wordNotes)) ?? []
    }
}

/// Закладки, любимые стихи, заметки и подсветка — в том же формате, что в веб-версии и во Flutter-версии:
/// файл «Мои данные» открывается в любой из них. Хранятся файлом «marks.json»; если его нет, но есть данные
/// Flutter-версии (тот же контейнер), они подхватываются
@MainActor
final class MarksStore: ObservableObject {
    @Published private(set) var data = MarksData() {
        didSet { reindex() }
    }
    private let url: URL
    /// Быстрый поиск «есть ли закладка / любимый у стиха»: текст главы спрашивает это у каждого стиха при каждой
    /// перестройке, а перебор всех закладок на каждый стих при нескольких окнах заметно тормозил
    private var bookmarkKeys: Set<String> = []
    private var favoriteKeys: Set<String> = []

    /// Выделенные слова по стихам: «книга.глава.стих» -> ключ слова текста -> стиль
    private var wordTextIndex: [String: [String: String]] = [:]
    /// То же по номерам Стронга: «книга.глава.стих» -> «номер#n/всего» -> стиль
    private var wordStrongIndex: [String: [String: String]] = [:]

    private func reindex() {
        bookmarkKeys = Set(data.bookmarks.map { Self.key($0.book, $0.chapter, $0.verse) })
        favoriteKeys = Set(data.favorites.map(\.id))
        var idx: [String: [String: String]] = [:]
        var sidx: [String: [String: String]] = [:]
        for m in data.wordMarks.values {
            let k = Self.key(m.book, m.chapter, m.verse)
            for t in m.texts { idx[k, default: [:]][t] = m.style }
            for s in m.strongKeys ?? [] { sidx[k, default: [:]][s] = m.style }
        }
        wordTextIndex = idx
        wordStrongIndex = sidx
    }

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        url = base.appendingPathComponent("marks.json")
        if let d = try? Data(contentsOf: url), let m = try? JSONDecoder().decode(MarksData.self, from: d) {
            data = m
        } else {
            let ud = UserDefaults.standard
            var m = MarksData()
            func dec<T: Decodable>(_ key: String, _ type: T.Type) -> T? {
                guard let s = ud.string(forKey: "flutter." + key), let d = s.data(using: .utf8) else { return nil }
                return try? JSONDecoder().decode(type, from: d)
            }
            m.bookmarks = dec("bookmarks", [MarkItem].self) ?? []
            m.favorites = dec("favorites", [MarkItem].self) ?? []
            m.notes = dec("notes", [String: NoteEntry].self) ?? [:]
            m.highlights = dec("highlights", [String: String].self) ?? [:]
            m.highlightLabels = dec("highlightLabels", [String: String].self) ?? [:]
            m.collections = dec("collections", [VerseCollection].self) ?? []
            data = m
            keepBrokenCopy(url) // файл был, но не разобрался — копия .bak, пока не записали поверх
        }
        reindex()
    }

    static func key(_ book: String, _ chapter: Int, _ verse: Int) -> String {
        "\(book).\(chapter).\(verse)"
    }

    // MARK: - Подсветка

    func highlight(_ key: String) -> String? {
        data.highlights[key]
    }

    func setHighlight(keys: [String], color: String?) {
        for k in keys {
            if let c = color { data.highlights[k] = c } else { data.highlights.removeValue(forKey: k) }
        }
        save()
    }

    // MARK: - Выделенные слова

    func wordMark(_ id: String) -> WordMark? {
        data.wordMarks[id]
    }

    /// Выделить слово (style — номер цвета или «bold»); nil — снять выделение
    func setWordMark(_ m: WordMark, style: String?) {
        if let style {
            var x = m
            x.style = style
            data.wordMarks[m.id] = x
        } else {
            data.wordMarks.removeValue(forKey: m.id)
        }
        save()
    }

    /// Слова текста стиха, выделенные из подстрочника: ключ «слово#n» -> номер цвета или «bold»
    func wordTextMarks(_ book: String, _ chapter: Int, _ verse: Int) -> [String: String] {
        wordTextIndex[Self.key(book, chapter, verse)] ?? [:]
    }

    /// Слова стиха, выделенные из подстрочника, по номерам Стронга: «номер#n/всего» -> номер цвета
    func wordStrongMarks(_ book: String, _ chapter: Int, _ verse: Int) -> [String: String] {
        wordStrongIndex[Self.key(book, chapter, verse)] ?? [:]
    }

    /// Признак для перестройки текста главы, когда слова выделили или сняли
    func wordMarksSignature(_ book: String, _ chapter: Int) -> String {
        let p = "\(book).\(chapter)."
        return data.wordMarks.values.filter { $0.id.hasPrefix(p) && !($0.texts.isEmpty && ($0.strongKeys ?? []).isEmpty) }.map { "\($0.id)\($0.style)\($0.texts.joined())\(($0.strongKeys ?? []).joined())" }.sorted().joined(separator: ",")
    }

    // MARK: - Слова в заметках

    func addWordNote(_ n: WordNote) {
        // то же слово того же места второй раз не добавляем
        guard !data.wordNotes.contains(where: { $0.book == n.book && $0.chapter == n.chapter && $0.verse == n.verse && $0.word == n.word && $0.src == n.src }) else { return }
        data.wordNotes.insert(n, at: 0)
        save()
    }

    func removeWordNote(_ id: String) -> (WordNote, Int)? {
        guard let i = data.wordNotes.firstIndex(where: { $0.id == id }) else { return nil }
        let n = data.wordNotes.remove(at: i)
        save()
        return (n, i)
    }

    func restoreWordNote(_ n: WordNote, at i: Int) {
        guard !data.wordNotes.contains(where: { $0.id == n.id }) else { return }
        data.wordNotes.insert(n, at: min(i, data.wordNotes.count))
        save()
    }

    // MARK: - Закладки

    func isBookmarked(_ book: String, _ chapter: Int, _ verse: Int) -> Bool {
        bookmarkKeys.contains(Self.key(book, chapter, verse))
    }

    func toggleBookmark(_ book: String, _ chapter: Int, _ verse: Int, text: String) {
        if let i = data.bookmarks.firstIndex(where: { $0.book == book && $0.chapter == chapter && $0.verse == verse }) {
            data.bookmarks.remove(at: i)
        } else {
            data.bookmarks.insert(MarkItem(book: book, chapter: chapter, verse: verse, text: text), at: 0)
        }
        save()
    }

    func removeBookmark(_ b: MarkItem) {
        data.bookmarks.removeAll { $0.id == b.id }
        save()
    }

    // MARK: - Любимые

    func isFavorite(_ key: String) -> Bool {
        favoriteKeys.contains(key)
    }

    func toggleFavorite(_ book: String, _ chapter: Int, _ verse: Int, text: String, part: Part? = nil) {
        let key = Self.key(book, chapter, verse)
        if let i = data.favorites.firstIndex(where: { $0.id == key }) {
            data.favorites.remove(at: i)
        } else {
            data.favorites.insert(MarkItem(book: book, chapter: chapter, verse: verse, text: text, part: part), at: 0)
        }
        save()
    }

    /// Любимая часть стиха: заменяет прежнюю отметку этого стиха
    func setFavoritePart(_ book: String, _ chapter: Int, _ verse: Int, text: String, part: Part) {
        let key = Self.key(book, chapter, verse)
        data.favorites.removeAll { $0.id == key }
        data.favorites.insert(MarkItem(book: book, chapter: chapter, verse: verse, text: text, part: part), at: 0)
        save()
    }

    func removeFavorite(_ key: String) {
        data.favorites.removeAll { $0.id == key }
        save()
    }

    // MARK: - Заметки

    func note(_ key: String) -> String? {
        data.notes[key]?.text
    }

    func setNote(_ key: String, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty {
            data.notes.removeValue(forKey: key)
        } else if var e = data.notes[key] {
            e.text = t
            e.updated = Date().timeIntervalSince1970 * 1000
            data.notes[key] = e
        } else {
            data.notes[key] = NoteEntry(text: t)
        }
        save()
    }

    // MARK: - Возврат удалённого («Отменить»)

    func restoreBookmark(_ b: MarkItem, at i: Int) {
        guard !data.bookmarks.contains(where: { $0.at == b.at && $0.id == b.id }) else { return }
        data.bookmarks.insert(b, at: min(i, data.bookmarks.count))
        save()
    }

    func restoreFavorite(_ b: MarkItem, at i: Int) {
        guard !isFavorite(b.id) else { return }
        data.favorites.insert(b, at: min(i, data.favorites.count))
        save()
    }

    func restoreNote(_ key: String, _ e: NoteEntry) {
        guard data.notes[key] == nil else { return }
        data.notes[key] = e
        save()
    }

    func restoreCollection(_ c: VerseCollection, at i: Int) {
        guard !data.collections.contains(where: { $0.id == c.id }) else { return }
        data.collections.insert(c, at: min(i, data.collections.count))
        save()
    }

    func restoreCollectionItem(_ id: String, _ item: MarkItem, at i: Int) {
        guard let k = data.collections.firstIndex(where: { $0.id == id }) else { return }
        data.collections[k].items.insert(item, at: min(i, data.collections[k].items.count))
        save()
    }

    func removeNote(_ key: String) -> NoteEntry? {
        guard let e = data.notes.removeValue(forKey: key) else { return nil }
        save()
        return e
    }

    // MARK: - Названия цветов и подборки

    /// Название цвета выделения: своё (из «Цветов выделений»), иначе обычное
    func colorName(_ c: HlColor) -> String {
        let s = (data.highlightLabels[c.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? c.name : s
    }

    func setColorLabel(_ id: String, _ text: String) {
        data.highlightLabels[id] = text
        save()
    }

    /// В подборку: существующую (id) или новую (id == nil, имя); стихи, уже бывшие в ней, не дублируются.
    /// Новая подборка — в начало списка. Возвращает название подборки
    @discardableResult
    func addToCollection(id: String?, name: String?, items: [MarkItem]) -> String? {
        var i = id.flatMap { cid in data.collections.firstIndex { $0.id == cid } }
        if i == nil {
            let n = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !n.isEmpty else { return nil }
            data.collections.insert(VerseCollection(id: String(Int(Date().timeIntervalSince1970 * 1000), radix: 36), name: n), at: 0)
            i = 0
        }
        guard let k = i else { return nil }
        var have = Set(data.collections[k].items.map { $0.id })
        for it in items where have.insert(it.id).inserted {
            var x = it
            x.text = String(x.text.prefix(200))
            x.at = Date().timeIntervalSince1970 * 1000
            data.collections[k].items.append(x)
        }
        save()
        return data.collections[k].name
    }

    func removeFromCollection(_ id: String, item: String) {
        guard let k = data.collections.firstIndex(where: { $0.id == id }) else { return }
        data.collections[k].items.removeAll { $0.id == item }
        save()
    }

    func removeCollection(_ id: String) {
        data.collections.removeAll { $0.id == id }
        save()
    }

    /// Стих есть хотя бы в одной подборке
    func inCollection(_ key: String) -> Bool {
        data.collections.contains { $0.items.contains { $0.id == key } }
    }

    // MARK: - Файл «Мои данные»

    /// Ключи файла «Мои данные» (значения — строки JSON, как в localStorage веб-версии)
    func exportEntries() -> [String: String] {
        func js<T: Encodable>(_ v: T) -> String {
            String(data: (try? JSONEncoder().encode(v)) ?? Data("null".utf8), encoding: .utf8) ?? "null"
        }
        return [
            "bookmarks": js(data.bookmarks),
            "favorites": js(data.favorites),
            "notes": js(data.notes),
            "highlights": js(data.highlights),
            "highlightLabels": js(data.highlightLabels),
            "collections": js(data.collections),
        ]
    }

    func importEntries(_ d: [String: String]) {
        func dec<T: Decodable>(_ key: String, _ type: T.Type) -> T? {
            guard let s = d[key], let x = s.data(using: .utf8) else { return nil }
            return try? JSONDecoder().decode(type, from: x)
        }
        // ключа нет — пусто; ключ есть, но не разобрался (иной вид полей) — остаётся своё, а не пустота
        func pick<T: Decodable>(_ key: String, _ type: T.Type, _ empty: T, _ cur: T) -> T {
            d[key] == nil ? empty : (dec(key, type) ?? cur)
        }
        var m = MarksData()
        m.bookmarks = pick("bookmarks", [MarkItem].self, [], data.bookmarks)
        m.favorites = pick("favorites", [MarkItem].self, [], data.favorites)
        m.notes = pick("notes", [String: NoteEntry].self, [:], data.notes)
        m.highlights = pick("highlights", [String: String].self, [:], data.highlights)
        m.highlightLabels = pick("highlightLabels", [String: String].self, [:], data.highlightLabels)
        m.collections = pick("collections", [VerseCollection].self, [], data.collections)
        data = m
        save()
    }

    private func save() {
        if let d = try? JSONEncoder().encode(data) {
            try? d.write(to: url, options: .atomic)
        }
    }
}

/// Открыть место в чтении (из поиска, закладок): ставит книгу, главу, стих и переключает на «Библию»
struct OpenVerse {
    var run: (String, Int, Int) -> Void = { _, _, _ in }

    func callAsFunction(_ book: String, _ chapter: Int, _ verse: Int) {
        run(book, chapter, verse)
    }
}

/// Открыть поиск; id — окно, из шапки которого его открыли (найденное откроется в нём), nil — поиск из нижнего меню
struct OpenSearch {
    var run: (UUID?) -> Void = { _ in }
}

private struct OpenSearchKey: EnvironmentKey {
    static let defaultValue = OpenSearch()
}

extension EnvironmentValues {
    var openSearch: OpenSearch {
        get { self[OpenSearchKey.self] }
        set { self[OpenSearchKey.self] = newValue }
    }
}

private struct OpenVerseKey: EnvironmentKey {
    static let defaultValue = OpenVerse()
}

extension EnvironmentValues {
    var openVerse: OpenVerse {
        get { self[OpenVerseKey.self] }
        set { self[OpenVerseKey.self] = newValue }
    }
}

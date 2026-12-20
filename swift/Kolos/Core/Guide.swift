import Foundation

/// «Путеводитель» и «Симфония»: данные — файлами на сайте (guide/ и symphony/, собирают scripts/build_guide.py и
/// build_symphony.py), как в веб-версии; читаются по мере надобности и хранятся, пока приложение открыто
enum GuideData {
    private static let bases = ["https://aobible.app/", "https://dubossarets-wq.github.io/ao-bible/"]
    private static let cache = Cache()

    private actor Cache {
        var map: [String: Any] = [:]
        func get(_ k: String) -> Any? { map[k] }
        func set(_ k: String, _ v: Any) { map[k] = v }
    }

    static func load<T: Decodable>(_ path: String, as: T.Type) async throws -> T {
        if let v = await cache.get(path) as? T { return v }
        var failure: Error = URLError(.badServerResponse)
        let enc = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? path
        for b in bases {
            guard let u = URL(string: b + enc) else { continue }
            do {
                let (data, resp) = try await URLSession.shared.data(from: u)
                guard (resp as? HTTPURLResponse)?.statusCode == 200 else { continue }
                let v = try JSONDecoder().decode(T.self, from: data)
                await cache.set(path, v)
                return v
            } catch {
                failure = error
            }
        }
        throw failure
    }

    static func index() async throws -> GuideIndex { try await load("guide/index.json", as: GuideIndex.self) }
    static func topic(_ id: String) async throws -> GuideTopic { try await load("guide/t/\(id).json", as: GuideTopic.self) }
    static func book(_ book: String) async throws -> [String: [GuideBookItem]] { try await load("guide/book/\(book).json", as: [String: [GuideBookItem]].self) }

    static func symIndex() async throws -> SymIndex { try await load("symphony/index.json", as: SymIndex.self) }
    static func symWords() async throws -> [SymWord] { try await load("symphony/words.json", as: [SymWord].self) }
    static func symLetter(_ letter: String) async throws -> [String: SymEntry] { try await load("symphony/w/\(letter).json", as: [String: SymEntry].self) }

    /// Подпись на языке интерфейса: русская — для русского, украинского и белорусского, иначе английская
    static func said(_ ru: String?, _ en: String?) -> String {
        let l = BookLocale.lang
        let v = (l == "ru" || l == "uk" || l == "be") ? ru : en
        return v ?? ru ?? en ?? ""
    }

    /// Буква симфонии: «Ё» лежит вместе с «Е»
    static func letterOf(_ word: String) -> String {
        let l = String(word.prefix(1)).uppercased()
        return l == "Ё" ? "Е" : l
    }

    static func fold(_ s: String) -> String {
        s.lowercased().replacingOccurrences(of: "ё", with: "е")
    }

    /// Ссылка «Ин 3:16–18» для «John.3.16-John.3.18»
    static func label(_ r: OsisRef) -> String {
        let short = Books.info(r.book)?.short ?? r.book
        var s = "\(short) \(r.chapter):\(r.verse)"
        if let ev = r.endVerse {
            if let ec = r.endChapter, ec != r.chapter { s += "–\(ec):\(ev)" } else if ev != r.verse { s += "–\(ev)" }
        }
        return s
    }

    /// Порядок книг для сортировки ссылок
    static let bookOrder: [String: Int] = {
        var m: [String: Int] = [:]
        for (i, id) in bookCategories.flatMap(\.ids).enumerated() { m[id] = i }
        return m
    }()
}

struct GuideSection: Decodable {
    let id: String
    let ru: String?
    let en: String?
    let topics: [String]
}

struct GuideTopicInfo: Decodable {
    let ru: String?
    let en: String?
    let n: Int?
}

struct GuideIndex: Decodable {
    let sections: [GuideSection]
    let topics: [String: GuideTopicInfo]
    let books: [String: Int]

    func name(_ id: String) -> String {
        topics[id].map { GuideData.said($0.ru, $0.en) } ?? id
    }
}

struct GuideItem: Decodable {
    let ru: String?
    let en: String?
    let r: [String]
    let f: [String]?
    let g: [String]?
}

struct GuidePart: Decodable {
    let ru: String?
    let en: String?
    let items: [GuideItem]
}

struct GuideTopic: Decodable {
    let id: String
    let ru: String?
    let en: String?
    let parts: [GuidePart]
}

struct GuideBookItem: Decodable {
    let t: String
    let r: String
    let ru: String?
    let en: String?
}

/// Симфония: книги и число стихов в главах — по ним номер стиха превращается в место
struct SymIndex: Decodable {
    let books: [SymBook]

    /// Все стихи слова: номера в файле — разностями
    func refs(_ e: SymEntry) -> [OsisRef] {
        var starts: [(from: Int, book: String, chapter: Int)] = []
        var n = 0
        for b in books {
            for (c, count) in b.counts.enumerated() {
                starts.append((n, b.id, c + 1))
                n += count
            }
        }
        var out: [OsisRef] = []
        var sum = 0
        for d in e.v {
            sum += d
            var lo = 0, hi = starts.count - 1
            while lo < hi {
                let mid = (lo + hi + 1) / 2
                if starts[mid].from <= sum { lo = mid } else { hi = mid - 1 }
            }
            let s = starts[lo]
            if let r = OsisRef("\(s.book).\(s.chapter).\(sum - s.from + 1)") { out.append(r) }
        }
        return out
    }
}

struct SymBook: Decodable {
    let id: String
    let counts: [Int]

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        id = try c.decode(String.self)
        counts = try c.decode([Int].self)
    }
}

/// Слово симфонии и число стихов с ним
struct SymWord: Decodable, Hashable {
    let word: String
    let n: Int

    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        word = try c.decode(String.self)
        n = try c.decode(Int.self)
    }
}

/// Форма слова: стихи (разностями), написания для подсветки, номера начальной формы (у «господа» их два)
struct SymEntry: Decodable {
    let v: [Int]
    let f: [String]
    let l: [Int]

    private enum K: String, CodingKey { case v, f, l }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        v = try c.decode([Int].self, forKey: .v)
        f = (try? c.decode([String].self, forKey: .f)) ?? []
        if let one = try? c.decode(Int.self, forKey: .l) {
            l = [one]
        } else {
            l = (try? c.decode([Int].self, forKey: .l)) ?? []
        }
    }
}

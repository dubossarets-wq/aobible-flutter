import Foundation

/// «Рукописи» (manuscripts.js и sinaiticus.js веб-версии, manuscripts.dart Flutter): в каких древних рукописях есть
/// стих. Снимок листа НЗ открывается в самом приложении (картинку грузим прямо с сервера библиотеки, копий нет;
/// место стиха на снимке — жёлтым, где оно проверено), остальные — ссылка на страницу стиха у владельца снимков.
/// Таблицы — копии из веб-версии (src/core/manuscripts.json, sinaiticus.json → Resources/):
///   nt — рукописи НЗ у INTF (Мюнстер) и отрезки стихов на одной странице: книга → [[рукопись, с гл., с ст., по гл., по ст., страница]];
///   ot — Ленинградский кодекс: ok — главы со ссылкой, m — где нумерация расходится с еврейской (Псалтирь, Иоиль,
///        Наум, Малахия), p — листы кодекса; ссылка — на цветной снимок листа на manuscripts.sefaria.org;
///   Синайский кодекс — свой сайт (codexsinaiticus.org); с 15.12.2026 он не отвечает, поэтому окно его проверяет.
struct Manuscript: Identifiable {
    let id: String
    let sign: String
    let year: Int
    let when: String
    let name: String
    let sub: String
    let url: URL
    /// Рукописи НЗ: документ и страница INTF, стих «Книга.гл.ст», подпись снимка
    var doc: Int? = nil
    var page: Int? = nil
    var vk = ""
    var credit = ""
    /// Снимок листа (после Manuscripts.withImages), лист («200r») и место стиха на снимке — [x, y, ш, в] в долях снимка
    var img: URL? = nil
    var folio = ""
    var mark: [[Double]]? = nil
    /// Подпись листа в разделе «Рукописи» («На листе: Быт 1:1–2:3») — вместо подписи стиха
    var note: String? = nil
}

/// Рукопись главы в разделе «Рукописи» и её листы со снимками (каждый лист — Manuscript со своим снимком)
struct ChapterManuscript: Identifiable {
    let m: Manuscript
    let leaves: [Manuscript]
    var id: String { m.id }
}

enum Manuscripts {
    private static func load(_ name: String) -> [String: Any] {
        guard let url = Bundle.main.url(forResource: name, withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [:] }
        return obj
    }

    private static let ms = load("manuscripts")
    private static let sin = load("sinaiticus")
    private static let ntvmr = "https://ntvmr.uni-muenster.de/manuscript-workspace"
    private static let siteLang = ["ru": "ru", "uk": "ru", "be": "ru", "de": "de"]

    private static var ru: Bool { ["ru", "uk", "be"].contains(BookLocale.lang) }
    private static func isNT(_ book: String) -> Bool { Books.info(book)?.t == "NT" }
    private static func ints(_ a: Any?) -> [Int] { (a as? [Any])?.compactMap { ($0 as? NSNumber)?.intValue } ?? [] }

    /// Адрес стиха на сайте Синайского кодекса или nil, если этого места в кодексе нет
    static func sinaiticusURL(_ book: String, _ chapter: Int, _ verse: Int) -> URL? {
        guard let b = (sin["books"] as? [String: Any])?[book] as? [String: Any], let no = (b["no"] as? NSNumber)?.intValue else { return nil }
        var c = chapter, v = verse
        for m in (b["map"] as? [Any]) ?? [] {
            let r = ints(m)
            guard r.count == 5 else { continue }
            if r[0] == chapter && verse >= r[1] && verse < r[1] + r[4] {
                c = r[2]
                v = r[3] + (verse - r[1])
                break
            }
        }
        if let have = b["have"] as? [Any] {
            let inside = have.contains { h in
                let r = ints(h)
                return r.count == 4 && (c > r[0] || (c == r[0] && v >= r[1])) && (c < r[2] || (c == r[2] && v <= r[3]))
            }
            if !inside { return nil }
        }
        let l = siteLang[BookLocale.lang] ?? "en"
        return URL(string: "https://codexsinaiticus.org/\(l)/manuscript.aspx?book=\(no)&chapter=\(c)&verse=\(v)&lid=\(l)&side=r&zoomSlider=0")
    }

    private static func ot(_ book: String) -> [String: Any]? { (ms["ot"] as? [String: Any])?[book] as? [String: Any] }
    private static func okChapter(_ book: String, _ chapter: Int) -> Bool {
        ((ot(book)?["ok"] as? [Any]) ?? []).contains { let r = ints($0); return r.count == 2 && chapter >= r[0] && chapter <= r[1] }
    }
    private static func lcURL(_ folio: String) -> URL? { URL(string: "https://manuscripts.sefaria.org/leningrad-color/BIB_LENCDX_\(folio).jpg") }

    /// Лист Ленинградского кодекса со стихом: отрезок листа (гл., ст., гл., ст.) и номер листа или nil (leningradUrl в manuscripts.js)
    private static func leningradPage(_ book: String, _ chapter: Int, _ verse: Int) -> ([Int], String)? {
        guard let o = ot(book), let pages = o["p"] as? [Any], okChapter(book, chapter) else { return nil }
        var c = chapter, v = verse
        for m in (o["m"] as? [Any]) ?? [] {
            let r = ints(m)
            guard r.count == 5 else { continue }
            if r[0] == chapter && verse >= r[1] && verse < r[1] + r[4] {
                c = r[2]
                v = r[3] + (verse - r[1])
                break
            }
        }
        // на стыке листов стих бывает на двух — берём лист, где он начинается (первый)
        for p in pages {
            guard let a = p as? [Any], a.count == 5, let f = a[4] as? String else { continue }
            let r = ints(Array(a.prefix(4)))
            guard r.count == 4 else { continue }
            if (c > r[0] || (c == r[0] && v >= r[1])) && (c < r[2] || (c == r[2] && v <= r[3])) {
                return (r, f)
            }
        }
        return nil
    }

    /// Рукописи со ссылкой на страницу стиха, от древних к более поздним
    static func list(_ book: String, _ chapter: Int, _ verse: Int) -> [Manuscript] {
        var out: [Manuscript] = []
        if isNT(book) {
            let nt = ms["nt"] as? [String: Any]
            let docs = (nt?["docs"] as? [[String: Any]]) ?? []
            for run in ((nt?["runs"] as? [String: Any])?[book] as? [Any]) ?? [] {
                let r = ints(run)
                guard r.count == 6, r[0] < docs.count else { continue }
                guard (chapter > r[1] || (chapter == r[1] && verse >= r[2])) && (chapter < r[3] || (chapter == r[3] && verse <= r[4])) else { continue }
                let d = docs[r[0]]
                let n = d["n"] as? String ?? ""
                if out.contains(where: { $0.id == n }) { continue } // страница одна: рукопись может быть двумя отрезками
                guard let url = URL(string: "\(ntvmr)?docID=\((d["id"] as? NSNumber)?.intValue ?? 0)&pageID=\(r[5])") else { continue }
                let c = d["c"] as? String ?? ""
                let lib = (ru ? d["lib"] : d["le"]) as? String ?? ""
                let hasImg = ((d["im"] as? NSNumber)?.intValue ?? 0) > 0
                out.append(Manuscript(
                    id: n, sign: n, year: (d["y"] as? NSNumber)?.intValue ?? 0,
                    when: String(localized: "\(c) в."),
                    name: (ru ? d["name"] : d["ne"]) as? String ?? n,
                    sub: lib,
                    url: url,
                    doc: hasImg ? (d["id"] as? NSNumber)?.intValue : nil, page: r[5], vk: "\(book).\(chapter).\(verse)",
                    credit: String(localized: "снимок: \(lib); INTF, Мюнстер")))
            }
        } else if let (_, f) = leningradPage(book, chapter, verse), let url = lcURL(f) {
            // снимок листа — в самом приложении, как у рукописей НЗ
            var m = leningrad(url)
            m.img = url
            m.folio = f
            out.append(m)
        }
        if !out.contains(where: { $0.id == "01" }), let url = sinaiticusURL(book, chapter, verse) {
            out.append(sinai(url))
        }
        return out.sorted { $0.year < $1.year }
    }

    private static func leningrad(_ url: URL) -> Manuscript {
        Manuscript(
            id: "B19a", sign: "B19a", year: 1008, when: String(localized: "\("1008") г."),
            name: ru ? "Ленинградский кодекс" : "Leningrad Codex",
            sub: ru ? "Российская национальная библиотека, Санкт-Петербург" : "National Library of Russia, Saint Petersburg",
            url: url,
            credit: ru ? "снимок: Российская национальная библиотека; Sefaria" : "image: National Library of Russia; Sefaria")
    }

    private static func sinai(_ url: URL) -> Manuscript {
        Manuscript(
            id: "01", sign: "01", year: 330, when: String(localized: "\("IV") в."),
            name: ru ? "Синайский кодекс" : "Codex Sinaiticus",
            sub: ru ? "Британская библиотека, Лондон, и др." : "British Library, London, and others",
            url: url)
    }

    // ——— Раздел «Рукописи»: книги и главы, где есть снимки (как на сайте и во Flutter) ———

    private static func sinaiticusChapter(_ book: String, _ c: Int) -> URL? {
        let vs = Versification.synodalVerses(book)
        let n = c - 1 < vs.count ? vs[c - 1] : 0
        guard n > 0 else { return nil }
        for v in 1...n { if let u = sinaiticusURL(book, c, v) { return u } }
        return nil
    }

    private static var ntDocs: [[String: Any]] { ((ms["nt"] as? [String: Any])?["docs"] as? [[String: Any]]) ?? [] }
    private static func ntRuns(_ book: String) -> [[Int]] {
        ((((ms["nt"] as? [String: Any])?["runs"] as? [String: Any])?[book] as? [Any]) ?? []).map { ints($0) }.filter { $0.count == 6 }
    }

    /// Есть ли в главе листы со снимками (Синайский-ссылка — только когда его сайт отвечает)
    static func chapterHas(_ book: String, _ c: Int, sinaiUp: Bool) -> Bool {
        if isNT(book) {
            let docs = ntDocs
            if ntRuns(book).contains(where: { $0[0] < docs.count && ((docs[$0[0]]["im"] as? NSNumber)?.intValue ?? 0) > 0 && c >= $0[1] && c <= $0[3] }) { return true }
        } else if okChapter(book, c) {
            return true
        }
        return sinaiUp && sinaiticusChapter(book, c) != nil
    }

    static func bookHas(_ book: String, sinaiUp: Bool) -> Bool {
        let n = Versification.synodalVerses(book).count
        return n > 0 && (1...n).contains { chapterHas(book, $0, sinaiUp: sinaiUp) }
    }

    private static func span(_ book: String, _ r: [Int]) -> String {
        let b = "\((Books.info(book)?.short ?? book).replacingOccurrences(of: ".", with: "")) \(r[0]):\(r[1])"
        return r[0] == r[2] ? "\(b)–\(r[3])" : "\(b) – \(r[2]):\(r[3])"
    }

    /// Рукописи главы и их листы по порядку
    @MainActor static func chapter(_ book: String, _ c: Int) async -> [ChapterManuscript] {
        var out: [ChapterManuscript] = []
        if isNT(book) {
            let docs = ntDocs
            var order: [Int] = []
            var byDoc: [Int: [Int: [Int]]] = [:] // рукопись → страница → отрезок
            var pageOrder: [Int: [Int]] = [:]
            for r in ntRuns(book) where c >= r[1] && c <= r[3] && r[0] < docs.count {
                if byDoc[r[0]] == nil { byDoc[r[0]] = [:]; order.append(r[0]) }
                // одна страница бывает несколькими отрезками — подпись от первого стиха до последнего
                if let was = byDoc[r[0]]?[r[5]] { byDoc[r[0]]?[r[5]] = [was[0], was[1], r[3], r[4]] }
                else { byDoc[r[0]]?[r[5]] = [r[1], r[2], r[3], r[4]]; pageOrder[r[0], default: []].append(r[5]) }
            }
            for di in order {
                let d = docs[di]
                let id = (d["id"] as? NSNumber)?.intValue ?? 0
                let n = d["n"] as? String ?? ""
                let lib = (ru ? d["lib"] : d["le"]) as? String ?? ""
                let map = ((d["im"] as? NSNumber)?.intValue ?? 0) > 0 ? await json("manuscripts/\(id).json") : [:]
                var leaves: [Manuscript] = []
                var first: URL?
                for page in pageOrder[di] ?? [] {
                    guard let url = URL(string: "\(ntvmr)?docID=\(id)&pageID=\(page)"), let r = byDoc[di]?[page] else { continue }
                    first = first ?? url
                    guard let hit = map[String(page)] as? [Any], let s = hit.first as? String, let img = URL(string: s) else { continue }
                    var l = Manuscript(id: "\(n)-\(page)", sign: n, year: 0, when: String(localized: "\(d["c"] as? String ?? "") в."),
                                       name: (ru ? d["name"] : d["ne"]) as? String ?? n, sub: lib, url: url,
                                       credit: String(localized: "снимок: \(lib); INTF, Мюнстер"))
                    l.img = img
                    l.folio = hit.count > 1 ? (hit[1] as? String ?? "") : ""
                    l.note = String(localized: "На листе: \(span(book, r))")
                    leaves.append(l)
                }
                guard let url = first else { continue }
                let m = Manuscript(id: n, sign: n, year: (d["y"] as? NSNumber)?.intValue ?? 0, when: String(localized: "\(d["c"] as? String ?? "") в."),
                                   name: (ru ? d["name"] : d["ne"]) as? String ?? n, sub: lib, url: url)
                out.append(ChapterManuscript(m: m, leaves: leaves))
            }
        } else if okChapter(book, c) {
            let vs = Versification.synodalVerses(book)
            let n = c - 1 < vs.count ? vs[c - 1] : 0
            var seen: [String] = []
            var leaves: [Manuscript] = []
            // где нумерация еврейская отличается (Псалтирь и др.), отрезок листа по-синодальному не подписать
            let shifted = ot(book)?["m"] != nil
            for v in stride(from: 1, through: n, by: 1) {
                guard let (r, f) = leningradPage(book, c, v), !seen.contains(f), let url = lcURL(f) else { continue }
                seen.append(f)
                var l = leningrad(url)
                l = Manuscript(id: "B19a-\(f)", sign: l.sign, year: l.year, when: l.when, name: l.name, sub: l.sub, url: url, credit: l.credit)
                l.img = url
                l.folio = f
                l.note = shifted ? "" : String(localized: "На листе: \(span(book, r))")
                leaves.append(l)
            }
            if let url = leaves.first?.url { out.append(ChapterManuscript(m: leningrad(url), leaves: leaves)) }
        }
        if !out.contains(where: { $0.m.id == "01" }), let u = sinaiticusChapter(book, c) {
            out.append(ChapterManuscript(m: sinai(u), leaves: []))
        }
        return out.sorted { $0.m.year < $1.m.year }
    }

    static func has(_ book: String, _ chapter: Int, _ verse: Int) -> Bool { !list(book, chapter, verse).isEmpty }

    /// Все рукописи НЗ с этим стихом — список у INTF
    static func allURL(_ book: String, _ chapter: Int, _ verse: Int) -> URL? {
        isNT(book) ? URL(string: "\(ntvmr)?indexContent=\(book).\(chapter).\(verse)") : nil
    }

    // ——— Снимки листов НЗ в самом приложении (как на сайте и во Flutter) ———
    // Адреса снимков — aobible.app/manuscripts/<docID>.json ({страница: [адрес, лист]}); отметки стихов —
    // aobible.app/manuscripts/marks/<docID>.json (scripts/build_manuscript_marks.py веб-версии): лист есть там, только
    // если строки на снимке сошлись с расшифровкой INTF. Картинку грузим прямо с сервера библиотеки.
    @MainActor private static var cache: [String: [String: Any]] = [:]
    @MainActor private static func json(_ path: String) async -> [String: Any] {
        if let c = cache[path] { return c }
        guard let u = URL(string: "https://aobible.app/\(path)") else { return [:] }
        let req = URLRequest(url: u, cachePolicy: .useProtocolCachePolicy, timeoutInterval: 20)
        guard let (data, resp) = try? await URLSession.shared.data(for: req) else { return [:] } // нет сети — в следующий раз
        if (resp as? HTTPURLResponse)?.statusCode != 200 {
            cache[path] = [:] // у рукописи нет отметок (палимпсест, папирус)
            return [:]
        }
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        cache[path] = obj
        return obj
    }

    /// Дописать снимки листов (и место стиха на снимке) к рукописям НЗ
    @MainActor static func withImages(_ items: [Manuscript]) async -> [Manuscript] {
        var out = items
        for i in out.indices {
            guard let doc = out[i].doc, let page = out[i].page else { continue }
            let imgs = await json("manuscripts/\(doc).json")
            guard let hit = imgs[String(page)] as? [Any], let s = hit.first as? String, let u = URL(string: s) else { continue }
            out[i].img = u
            out[i].folio = hit.count > 1 ? (hit[1] as? String ?? "") : ""
            let marks = await json("manuscripts/marks/\(doc).json")
            out[i].mark = markRects(marks[String(page)] as? [String: Any], out[i].vk)
        }
        return out
    }

    /// Прямоугольники стиха на снимке, по одному на колонку (markRects в manuscripts.js); нет отметки — nil.
    /// g: [[x0, x1, y0, шаг, строк заголовка, строк] | null, …] (×10000), v: {стих: [кол., строка, кол., строка]}
    static func markRects(_ pg: [String: Any]?, _ key: String) -> [[Double]]? {
        guard let pg, let v = (pg["v"] as? [String: Any])?[key], let grid = pg["g"] as? [Any] else { return nil }
        let r = ints(v)
        guard r.count == 4, r[2] >= r[0] else { return nil }
        var out: [[Double]] = []
        for c in r[0]...r[2] {
            guard c >= 1, c - 1 < grid.count else { return nil }
            // колонка не сошлась с расшифровкой (null) — эта часть стиха без отметки
            guard let g = (grid[c - 1] as? [Any])?.compactMap({ ($0 as? NSNumber)?.doubleValue }), g.count == 6 else { continue }
            let skip = Int(g[4]), n = Int(g[5])
            let a = max(skip + 1, c == r[0] ? r[1] : 1)
            let b = min(n, c == r[2] ? r[3] : n)
            if b < a { continue }
            let pad = (g[1] - g[0]) * 0.05
            let top = g[2] + Double(a - 1 - skip) * g[3] - 0.6 * g[3]
            let bot = g[2] + Double(b - 1 - skip) * g[3] + 0.48 * g[3]
            out.append([(g[0] - pad) / 1e4, top / 1e4, (g[1] - g[0] + 2 * pad) / 1e4, (bot - top) / 1e4])
        }
        return out.isEmpty ? nil : out
    }

    /// Подпись листа: «л. 12 об.», «с. 1235» (folioLabel в manuscripts.js)
    static func folioLabel(_ f: String) -> String {
        if f.isEmpty { return "" }
        if let m = f.wholeMatch(of: /0*(\d+)([rvRV])/) {
            let n = String(Int(m.1) ?? 0)
            return m.2.lowercased() == "v" ? String(localized: "л. \(n) об.") : String(localized: "л. \(n)")
        }
        if f.allSatisfy(\.isNumber) { return String(localized: "с. \(String(Int(f) ?? 0))") }
        return f
    }

    // Отвечает ли сайт Синайского кодекса; ответ помним 5 минут
    private static var checkedAt = Date.distantPast
    private static var lastUp = true
    @MainActor static func sinaiticusUp() async -> Bool {
        if Date().timeIntervalSince(checkedAt) < 300 { return lastUp }
        var req = URLRequest(url: URL(string: "https://codexsinaiticus.org/favicon.ico")!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        req.httpMethod = "HEAD"
        let ok = (try? await URLSession.shared.data(for: req)) != nil
        checkedAt = Date()
        lastUp = ok
        return ok
    }
}

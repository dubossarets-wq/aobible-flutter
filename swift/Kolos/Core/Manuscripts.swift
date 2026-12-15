import Foundation

/// «Рукописи» (manuscripts.js и sinaiticus.js веб-версии, manuscripts.dart Flutter): в каких древних рукописях есть
/// стих, у каждой — ссылка на страницу этого стиха на сайте владельца снимков. Сами снимки приложение не хранит и не
/// показывает: права у библиотек, они разрешают смотреть снимки только на своих сайтах.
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

    /// Лист Ленинградского кодекса со стихом: адрес снимка или nil (leningradUrl в manuscripts.js)
    private static func leningradURL(_ book: String, _ chapter: Int, _ verse: Int) -> URL? {
        guard let o = (ms["ot"] as? [String: Any])?[book] as? [String: Any], let pages = o["p"] as? [Any],
              ((o["ok"] as? [Any]) ?? []).contains(where: { let r = ints($0); return r.count == 2 && chapter >= r[0] && chapter <= r[1] }) else { return nil }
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
                return URL(string: "https://manuscripts.sefaria.org/leningrad-color/BIB_LENCDX_\(f).jpg")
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
                out.append(Manuscript(
                    id: n, sign: n, year: (d["y"] as? NSNumber)?.intValue ?? 0,
                    when: String(localized: "\(c) в."),
                    name: (ru ? d["name"] : d["ne"]) as? String ?? n,
                    sub: (ru ? d["lib"] : d["le"]) as? String ?? "",
                    url: url))
            }
        } else if let url = leningradURL(book, chapter, verse) {
            out.append(Manuscript(
                id: "B19a", sign: "B19a", year: 1008, when: String(localized: "\("1008") г."),
                name: ru ? "Ленинградский кодекс" : "Leningrad Codex",
                sub: ru ? "Российская национальная библиотека, Санкт-Петербург" : "National Library of Russia, Saint Petersburg",
                url: url))
        }
        if let url = sinaiticusURL(book, chapter, verse) {
            out.append(Manuscript(
                id: "01", sign: "01", year: 330, when: String(localized: "\("IV") в."),
                name: ru ? "Синайский кодекс" : "Codex Sinaiticus",
                sub: ru ? "Британская библиотека, Лондон, и др." : "British Library, London, and others",
                url: url))
        }
        return out.sorted { $0.year < $1.year }
    }

    static func has(_ book: String, _ chapter: Int, _ verse: Int) -> Bool { !list(book, chapter, verse).isEmpty }

    /// Все рукописи НЗ с этим стихом — список у INTF
    static func allURL(_ book: String, _ chapter: Int, _ verse: Int) -> URL? {
        isNT(book) ? URL(string: "\(ntvmr)?indexContent=\(book).\(chapter).\(verse)") : nil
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

import Foundation

// Сопоставление слов синодального стиха (RST+) со словами оригинала (ВЗ — OSHB, НЗ — Робинсон — Пирпонт) по номерам
// Стронга — порт alignVerse / ruInterlinear из interlinear.dart. Нужно окну слова: «В этом стихе» — точная форма
// слова оригинала, которое стоит за нажатым русским словом.

/// Слово или промежуток разобранного стиха
struct ILTok {
    let isWord: Bool
    let text: String
    var strongs: [String] = []
    var morph: [String] = []
    var orig: String? = nil
    var italic = false
}

/// Русское слово стиха с его оригиналом
struct RuWord {
    let text: String
    let orig: String
    let origMorph: String?
    let num: String?
}

/// Слово оригинала: накапливает русские слова, которыми оно передано
final class OWord {
    let text: String
    let num: String?
    let morph: String?
    var gloss: [String] = []
    init(text: String, num: String?, morph: String?) {
        self.text = text
        self.num = num
        self.morph = morph
    }
}

enum Align {
    private static let wordRe = try! NSRegularExpression(pattern: "[\\p{L}\\p{M}]+(?:[-’'][\\p{L}\\p{M}]+)*")
    private static let strongRe = try! NSRegularExpression(pattern: "^([HG])0*(\\d+)([a-z]?)$", options: [.caseInsensitive])
    private static let cantillation = try! NSRegularExpression(pattern: "[\\u0591-\\u05BD\\u05AF\\u05C0]")

    /// Разбор стиха: {слово|номера|морфология|оригинал}, ‹добавленное›; слово без номеров — обычные слова
    static func tokenize(_ text: String) -> [ILTok] {
        var out: [ILTok] = []
        var italic = false
        func plain(_ s: String) {
            let ns = s as NSString
            var last = 0
            for m in wordRe.matches(in: s, range: NSRange(location: 0, length: ns.length)) {
                if m.range.location > last {
                    out.append(ILTok(isWord: false, text: ns.substring(with: NSRange(location: last, length: m.range.location - last)), italic: italic))
                }
                out.append(ILTok(isWord: true, text: ns.substring(with: m.range), italic: italic))
                last = m.range.location + m.range.length
            }
            if last < ns.length { out.append(ILTok(isWord: false, text: ns.substring(from: last), italic: italic)) }
        }
        let c = Array(text)
        var i = 0
        while i < c.count {
            let ch = c[i]
            if ch == "‹" {
                italic = true
                i += 1
            } else if ch == "›" {
                italic = false
                i += 1
            } else if ch == "{" {
                guard let end = c[i...].firstIndex(of: "}") else {
                    plain(String(c[i...]))
                    break
                }
                let p = String(c[(i + 1)..<end]).components(separatedBy: "|")
                let strongs = p.count > 1 ? p[1].split(whereSeparator: { $0.isWhitespace }).map(String.init) : []
                let morph = p.count > 2 ? p[2].split(whereSeparator: { $0.isWhitespace }).map(String.init) : []
                let o = p.count > 3 ? p[3] : ""
                if !strongs.isEmpty {
                    out.append(ILTok(isWord: true, text: p[0], strongs: strongs, morph: morph, orig: o.isEmpty ? nil : o, italic: italic))
                } else {
                    plain(p[0])
                }
                i = end + 1
            } else {
                var j = i
                while j < c.count, !"‹›{".contains(c[j]) { j += 1 }
                plain(String(c[i..<j]))
                i = j
            }
        }
        return out
    }

    /// «H0430» → «H430», «h1254a» → «H1254» (без буквы-суффикса)
    static func strongNum(_ s: String) -> String {
        let ns = s as NSString
        guard let m = strongRe.firstMatch(in: s, range: NSRange(location: 0, length: ns.length)) else { return s }
        return ns.substring(with: m.range(at: 1)).uppercased() + ns.substring(with: m.range(at: 2))
    }

    static func originalFor(_ book: String) -> String? {
        switch Books.info(book)?.t {
        case "OT": return "oshb"
        case "NT": return "byz-rp2018"
        default: return nil
        }
    }

    // в греческом тексте у всех форм глагола один номер, а в RST+ у отдельных форм свои
    private static let same: [[String]] = [
        ["G1510", "G2258", "G2071", "G2070", "G2075", "G2076", "G2468", "G5600", "G1488", "G1526", "G2277"],
        ["G3004", "G2036", "G2046", "G4483"],
        ["G3708", "G1492", "G3700"],
        ["G2068", "G5315"],
        ["G5143", "G1408"],
    ]
    private static let aliases: [String: [String]] = {
        var m: [String: [String]] = [:]
        for g in same { for n in g { m[n] = g } }
        return m
    }()

    /// Русский перевод с разметкой, по которому строится сопоставление (RST+, иначе первый русский с номерами)
    @MainActor
    static func taggedRu(_ store: ModuleStore) -> InstalledModule? {
        store.bibles.first { $0.id == "rst-plus" } ?? store.bibles.first { $0.strongs && $0.language == "ru" && !$0.interlinear }
    }

    /// Разбор слова оригинала из подстрочника (у Винокурова морфологии нет): то же по счёту слово с этим номером
    /// в греческом (еврейском) тексте стиха — его код Робинсона / OSHB
    @MainActor
    static func origMorph(store: ModuleStore, book: String, chapter: Int, verse: Int, num: String, occurrence: Int) -> String? {
        guard let id = originalFor(book), store.module(id) != nil,
              let raw = store.verseRaw(module: id, book: book, chapter: chapter, verse: verse) else { return nil }
        let key = strongNum(num)
        let names = Set(aliases[key] ?? [key])
        let same = tokenize(raw).filter { $0.isWord && $0.strongs.first.map { names.contains(strongNum($0)) } == true }
        guard !same.isEmpty else { return nil }
        return same[min(occurrence, same.count - 1)].morph.first
    }

    /// Слова синодального стиха, под каждым — слово оригинала (если нашлось)
    @MainActor
    static func ruWords(store: ModuleStore, book: String, chapter: Int, verse: Int) -> [RuWord]? {
        guard let id = originalFor(book), store.module(id) != nil else { return nil }
        let orig = store.verseRaw(module: id, book: book, chapter: chapter, verse: verse)
        let ru = taggedRu(store).flatMap { store.verseRaw(module: $0.id, book: book, chapter: chapter, verse: verse) }
        var queues: [String: [OWord]] = [:]
        for t in tokenize(orig ?? "") where t.isWord {
            let k = t.strongs.first.map(strongNum)
            let clean = cantillation.stringByReplacingMatches(in: t.text, range: NSRange(location: 0, length: (t.text as NSString).length), withTemplate: "")
            let w = OWord(text: clean, num: k, morph: t.morph.first)
            if let k { queues[k, default: []].append(w) }
        }
        guard let ru else { return [] }
        var last: [String: OWord] = [:]
        func take(_ k: String) -> OWord? {
            for n in aliases[k] ?? [k] {
                if var q = queues[n], !q.isEmpty {
                    let w = q.removeFirst()
                    queues[n] = q
                    last[k] = w
                    return w
                }
            }
            return nil
        }
        var out: [RuWord] = []
        var prevKey: String?
        var prevOrig: OWord?
        var gap = false
        for t in tokenize(ru) {
            if !t.isWord {
                if !t.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { gap = true }
                continue
            }
            let k = t.strongs.first.map(strongNum)
            var o: OWord?
            if let k, k == prevKey, !gap {
                prevOrig?.gloss.append(t.text)
            } else if let k {
                let fresh = take(k)
                fresh?.gloss.append(t.text)
                o = fresh ?? last[k]
                prevOrig = fresh
            }
            for extra in t.strongs.dropFirst() { _ = take(strongNum(extra)) }
            out.append(RuWord(text: t.text, orig: o?.text ?? "", origMorph: o?.morph, num: o != nil ? k : nil))
            prevKey = k
            gap = false
        }
        return out
    }
}

// MARK: - Подстрочник Септуагинты

/// Слово Септуагинты со значением по словарю
struct LxxWord {
    let text: String
    let num: String?
    let strongs: [String]
    var gloss: String
    /// Значение — из подстрочника Винокурова (перевод именно этого слова в этом стихе), а не из словаря
    var fromVin = false
    /// Слово синодального стиха, которое стоит за этим словом Септуагинты («бог#1» — второе «Бог» в стихе):
    /// по нему выделенное в подстрочнике слово подсвечивается в тексте чтения. nil — пары в синодальном стихе нет
    var synKey: String? = nil
}

extension Align {
    private static func ruKey(_ s: String) -> String { s.lowercased().replacingOccurrences(of: "ё", with: "е") }

    /// Книги Ветхого Завета, для которых в модуле Винокурова есть подстрочный перевод
    static let vinOTBooks: Set<String> = ["Gen", "Exod", "Lev", "Num", "Deut", "Ruth", "Ezra", "Tob", "Jdt", "Esth", "Eccl", "Song",
        "Isa", "Lam", "EpJer", "Bar", "Dan", "Hos", "Joel", "Amos", "Obad", "Jonah", "Mic", "Nah", "Hab", "Zeph", "Hag", "Zech", "Mal"]

    /// Слово подстрочника Винокурова: греческое, русское и номера Стронга (у части слов Ветхого Завета номера нет)
    typealias VinWord = (orig: String, gloss: String, strongs: [String])

    /// Запись слова в модуле: {русское|номер Стронга|разбор|греческое}
    private static let vinPattern = try! NSRegularExpression(pattern: #"\{([^|{}]*)\|([^|{}]*)\|[^|{}]*\|([^{}]*)\}"#)

    /// Стих Ветхого Завета из модуля Винокурова — его слова как есть (греческий текст Ральфса); nil — перевода нет
    @MainActor
    static func vinVerse(store: ModuleStore, book: String, chapter: Int, verse: Int) -> [VinWord]? {
        guard vinOTBooks.contains(book), store.module("vin-interlinear") != nil,
              let raw = store.verseRaw(module: "vin-interlinear", book: book, chapter: chapter, verse: verse) else { return nil }
        let ns = raw as NSString
        let words: [VinWord] = vinPattern.matches(in: raw, range: NSRange(location: 0, length: ns.length)).map { m -> VinWord in
            let rus = ns.substring(with: m.range(at: 1))
            let strongs = ns.substring(with: m.range(at: 2)).split(separator: " ").map(String.init)
            return (orig: ns.substring(with: m.range(at: 3)), gloss: rus == "·" ? "" : rus, strongs: strongs)
        }
        return words.isEmpty ? nil : words
    }

    /// Подстрочник Ветхого Завета по Септуагинте (издание Свита): греческие слова в порядке LXX, под каждым — значение
    /// по номеру Стронга — только из вариантов перевода этого номера («Симфония RST+», основные — не реже 10 % от самого
    /// частого): вариант, что стоит в синодальном стихе (сохраняет форму), иначе — самый частый; нет «Симфонии» — начало
    /// статьи русского словаря Стронга. Чужие слова стиха (похожие или «по месту») словам с номером не подставляются
    @MainActor
    static func lxxWords(store: ModuleStore, raw: String, book: String, chapter: Int, verse: Int) -> [LxxWord] {
        // где есть перевод Винокурова, слова — его (Ральфс), а не Свита; подбор по синодальному стиху ниже нужен
        // и им — для подсветки того же слова в тексте чтения
        let vin = vinVerse(store: store, book: book, chapter: chapter, verse: verse)
        var words: [LxxWord]
        if let vin {
            words = vin.map { LxxWord(text: $0.orig, num: $0.strongs.first.map(strongNum), strongs: $0.strongs, gloss: "") }
        } else {
            words = tokenize(raw).filter { $0.isWord }.map {
                LxxWord(text: $0.text, num: $0.strongs.first.map(strongNum), strongs: $0.strongs, gloss: "")
            }
        }
        /// под словами — перевод Винокурова, а не значения по словарю
        func withVin(_ list: [LxxWord]) -> [LxxWord] {
            guard let vin, vin.count == list.count else { return list }
            var out = list
            for i in out.indices {
                out[i].gloss = vin[i].gloss
                out[i].fromVin = true
            }
            return out
        }
        guard words.contains(where: { $0.num != nil }) else { return withVin(words) }
        // слова синодального стиха — из первого установленного синодального текста, где этот стих есть
        var synText = ""
        for id in ["rst-plus", "rst", "rst-dc"] where store.module(id) != nil {
            if let v = store.verseRaw(module: id, book: book, chapter: chapter, verse: verse), !v.isEmpty {
                synText = v
                break
            }
        }
        var syn: [(text: String, key: String, used: Bool)] = tokenize(Markup.plain(synText)).filter { $0.isWord }.map { ($0.text, ruKey($0.text), false) }
        let symphony = store.module("rst-symphony")
        let dict = store.module("strongs-ru-greek")
        // слова без номера Стронга (имена, «ἀκατασκεύαστος»): значение — из «Лемм Септуагинты» (номера L…, G6000+)
        if let own = store.module("lxx-lemmas") {
            for i in words.indices {
                // только номера «Лемм Септуагинты» (L… и выше G5624): обычные номера Стронга запрашивать у словаря не нужно
                guard let num = words[i].num, num.hasPrefix("L") || (Int(num.dropFirst()) ?? 0) > 5624,
                      let e = store.dictEntry(module: own, key: num), let d = e["definition"] as? String, !d.isEmpty else { continue }
                words[i].gloss = d
            }
        }
        var optCache: [String: [String]] = [:]
        func options(_ sn: String) -> [String] {
            if let c = optCache[sn] { return c }
            var all: [(word: String, count: Double, order: Int)] = []
            if let m = symphony {
                for n in aliases[sn] ?? [sn] {
                    guard let r = store.dictEntry(module: m, key: n)?["renderings"] as? [[Any]] else { continue }
                    for x in r {
                        guard let w = x.first as? String else { continue }
                        let c = x.count > 1 ? ((x[1] as? NSNumber)?.doubleValue ?? 0) : 0
                        all.append((w, c, all.count))
                    }
                }
            }
            all.sort { $0.count != $1.count ? $0.count > $1.count : $0.order < $1.order }
            // только основные варианты перевода: не реже 10 % от самого частого (у γάρ — «ибо», а редкое «что» отбрасывается)
            let top = all.first?.count ?? 0
            var out: [String] = []
            for x in all where top <= 0 || x.count >= top * 0.1 {
                let kept = String(String.UnicodeScalarView(x.word.unicodeScalars.filter { CharacterSet.letters.contains($0) || CharacterSet.whitespaces.contains($0) || $0 == "-" }))
                let key = ruKey(kept).trimmingCharacters(in: .whitespaces)
                if !key.isEmpty { out.append(key) }
            }
            optCache[sn] = out
            return out
        }
        // какое слово синодального стиха стоит за словом Септуагинты (для привязки соседних слов без номера)
        var matched = [Int?](repeating: nil, count: words.count)
        func pick(_ wi: Int, _ same: (String, String) -> Bool) {
            guard let num = words[wi].num else { return }
            for o in options(num) {
                if let si = syn.firstIndex(where: { !$0.used && same(o, $0.key) }) {
                    syn[si].used = true
                    matched[wi] = si
                    words[wi].gloss = syn[si].text
                    return
                }
            }
        }
        let silent: Set<String> = ["G3588"] // артикль — без отдельного перевода
        let todo = words.indices.filter { words[$0].num != nil && !silent.contains(words[$0].num ?? "") }
        for i in todo { pick(i) { $0 == $1 } }
        // слово с номером Стронга переводится только по своему номеру: вариант из «Симфонии», который стоит в синодальном
        // стихе, а нет его — самый частый вариант (ниже). Похожие слова и слова «по месту» ему не подставляются.
        // Слова без номера Стронга (имена, «ἀκατασκεύαστος») — по оставшимся словам синодального
        // стиха между уже сопоставленными соседями: сколько слов без перевода, столько же свободных слов — по порядку
        var gi = 0
        while gi < words.count {
            // пропускаются артикли, слова со значением из «Лемм Септуагинты» и все слова с номером Стронга
            func skip(_ i: Int) -> Bool { silent.contains(words[i].num ?? "") || (matched[i] == nil && (!words[i].gloss.isEmpty || words[i].num != nil)) }
            if matched[gi] != nil || skip(gi) { gi += 1; continue }
            var gj = gi
            var run: [Int] = []
            while gj < words.count, matched[gj] == nil || skip(gj) {
                if !skip(gj) { run.append(gj) }
                gj += 1
            }
            let lo = (0..<gi).reversed().compactMap { matched[$0] }.first ?? -1
            let hi = (gj..<words.count).compactMap { matched[$0] }.first ?? syn.count
            let free = lo + 1 < hi ? (lo + 1..<hi).filter { !syn[$0].used } : []
            if free.count == run.count {
                for (k, wi) in run.enumerated() {
                    syn[free[k]].used = true
                    matched[wi] = free[k]
                    words[wi].gloss = syn[free[k]].text
                }
            }
            gi = gj
        }
        for i in todo where words[i].gloss.isEmpty {
            guard let num = words[i].num else { continue }
            let first = options(num).first
            let def = dict.flatMap { store.dictEntry(module: $0, key: num)?["definition"] as? String } ?? ""
            let start = def.split(whereSeparator: { ",;(".contains($0) }).first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
            words[i].gloss = first ?? start
        }
        // ключи слов синодального стиха так же, как их считает текст чтения: «слово#n» — n-е такое слово в стихе
        var occ: [String: Int] = [:]
        let synKeys = syn.map { w -> String in
            let k = WordKey.norm(w.text)
            let n = occ[k, default: 0]
            occ[k] = n + 1
            return "\(k)#\(n)"
        }
        for i in words.indices {
            if let si = matched[i], si < synKeys.count { words[i].synKey = synKeys[si] }
        }
        return withVin(words)
    }
}

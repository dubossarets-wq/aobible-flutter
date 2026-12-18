import SwiftUI

/// «Разночтения» (core/variants.js и VariantsSheet.jsx веб-версии, variants.dart во Flutter): стих в девяти печатных
/// изданиях греческого Нового Завета — Textus Receptus, византийский текст и критические издания. Одинаковые по тексту
/// издания — одной карточкой; у остальных цветом показано, чем они отличаются от образца. «Вся глава» — стихи, где
/// издания расходятся. Таблицы — aobible.app/variants/<книга>.json: грузим при первом открытии книги и храним на
/// устройстве. Сравнение — по словам без ударений, придыханий, регистра и знаков препинания.
enum Variants {
    struct Edition {
        let id, trad, ru, en, year, abbr: String
        var label: String { (["ru", "uk", "be"].contains(BookLocale.lang) ? ru : en) + " " + year }
    }

    static let editions = [
        Edition(id: "stephanus1550", trad: "tr", ru: "Стефанус", en: "Stephanus", year: "1550", abbr: "TR 1550"),
        Edition(id: "elzevir1624", trad: "tr", ru: "Эльзевир", en: "Elzevir", year: "1624", abbr: "Elz 1624"),
        Edition(id: "tr1894", trad: "tr", ru: "Скривенер", en: "Scrivener", year: "1894", abbr: "TR 1894"),
        Edition(id: "byz-rp2018", trad: "byz", ru: "Робинсон — Пирпонт", en: "Robinson–Pierpont", year: "2018", abbr: "RP 2018"),
        Edition(id: "antoniades1904", trad: "byz", ru: "Патриарший текст", en: "Patriarchal Text", year: "1904", abbr: "PT 1904"),
        Edition(id: "tregelles", trad: "crit", ru: "Трегеллес", en: "Tregelles", year: "1857–1879", abbr: "Treg"),
        Edition(id: "tischendorf", trad: "crit", ru: "Тишендорф", en: "Tischendorf", year: "1869–1872", abbr: "Tisch"),
        Edition(id: "wh1881", trad: "crit", ru: "Уэсткотт — Хорт", en: "Westcott–Hort", year: "1881", abbr: "WH"),
        Edition(id: "sblgnt", trad: "crit", ru: "SBLGNT", en: "SBLGNT", year: "2010", abbr: "SBLGNT"),
    ]
    static func ed(_ id: String) -> Edition { editions.first { $0.id == id } ?? editions[0] }
    static let bases = ["stephanus1550", "byz-rp2018", "sblgnt"]
    static let kinds = ["add", "miss", "rep", "gram", "move", "spell"]

    // ——— данные ———
    @MainActor private static var cache: [String: [String: Any]] = [:]

    @MainActor static func load(_ book: String) async -> [String: Any]? {
        if let c = cache[book] { return c }
        let dir = URL.applicationSupportDirectory.appending(path: "variants")
        let file = dir.appending(path: "\(book).json")
        var data: Data?
        if let u = URL(string: "https://aobible.app/variants/\(book).json"),
           let (d, r) = try? await URLSession.shared.data(for: URLRequest(url: u, timeoutInterval: 30)),
           (r as? HTTPURLResponse)?.statusCode == 200 {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try? d.write(to: file)
            data = d
        } else {
            data = try? Data(contentsOf: file) // без связи — то, что уже скачано
        }
        guard let data, let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        cache[book] = obj
        return obj
    }

    struct W {
        let pre, w, strong, post, k: String
        var full: String { pre + w + post }
    }

    /// Ключ сравнения: без диакритики, регистра, апострофов; конечная сигма — как обычная
    static func key(_ w: String) -> String {
        var out = ""
        for u in w.decomposedStringWithCanonicalMapping.unicodeScalars {
            if (0x300...0x36F).contains(u.value) || !u.properties.isAlphabetic { continue }
            let l = String(u).lowercased()
            out += l == "ς" ? "σ" : l
        }
        return out
    }

    private static func distance(_ a: String, _ b: String) -> Double {
        let a = Array(a), b = Array(b), m = b.count
        var prev = Array(0...m)
        if !a.isEmpty {
            for i in 1...a.count {
                var cur = [Int](repeating: 0, count: m + 1)
                cur[0] = i
                if m > 0 {
                    for j in 1...m {
                        cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
                    }
                }
                prev = cur
            }
        }
        return Double(prev[m]) / Double(max(1, a.count, m))
    }

    private static func dropLast(_ x: String, _ set: Set<Character>) -> String {
        if let l = x.last, set.contains(l) { return String(x.dropLast()) }
        return x
    }

    private static func sameSpelling(_ a: String, _ b: String, _ wa: String, _ wb: String) -> Bool {
        if a == b { return true }
        if dropLast(a, ["ν", "σ"]) == dropLast(b, ["ν", "σ"]) { return true } // подвижное ν, ς
        let s = a.count <= b.count ? a : b, l = a.count <= b.count ? b : a
        if s.count <= 4 && l.hasPrefix(s) && l.count - s.count <= 2 { return true } // элизия
        func asp(_ x: String) -> String {
            guard let c = x.last else { return x }
            let r: [Character: String] = ["θ": "τ", "φ": "π", "χ": "κ"]
            return r[c].map { String(x.dropLast()) + $0 } ?? x
        }
        if asp(a) == asp(b) { return true }
        if wa.first?.isUppercase == true && wb.first?.isUppercase == true { return true } // имена собственные
        return false
    }

    /// Слова стиха в издании; .absent — стиха нет (0), .none — такого номера нет (null)
    enum Words { case words([W]), absent, none }

    static func editionWords(_ row: [Any], _ i: Int) -> Words {
        guard i + 1 < row.count else { return .none }
        let ids = row[i + 1]
        guard let list = ids as? [Any] else { return (ids as? NSNumber)?.intValue == 0 ? .absent : .none }
        let words = row[0] as? [Any] ?? []
        return .words(list.compactMap { n in
            guard let n = (n as? NSNumber)?.intValue, n < words.count, let s = words[n] as? String else { return nil }
            let p = s.components(separatedBy: "|")
            func at(_ k: Int) -> String { k < p.count ? p[k] : "" }
            return W(pre: at(0), w: at(1), strong: at(2), post: at(3), k: key(at(1)))
        })
    }

    struct Item {
        let t: W
        var k: String
        var ghost = false
    }

    struct Cmp {
        let items: [Item]
        let counts: [String: Int]
        var significant: Bool { ["add", "miss", "rep", "gram", "move"].contains { (counts[$0] ?? 0) > 0 } }
    }

    static func compare(_ base: [W], _ other: [W]) -> Cmp {
        let n = base.count, m = other.count
        var L = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        if n > 0 && m > 0 {
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    L[i][j] = base[i].k == other[j].k ? L[i + 1][j + 1] + 1 : max(L[i + 1][j], L[i][j + 1])
                }
            }
        }
        var out: [Item] = []
        var D: [W] = [], I: [W] = []
        func flush() {
            var usedD = Set<Int>()
            var kind: [Int: String] = [:] // номер в I → вид отличия
            for (yi, y) in I.enumerated() {
                for (xi, x) in D.enumerated() where !usedD.contains(xi) && !y.strong.isEmpty && x.strong == y.strong {
                    usedD.insert(xi)
                    kind[yi] = sameSpelling(x.k, y.k, x.w, y.w) ? "spell" : "gram"
                    break
                }
            }
            var freeD = D.indices.filter { !usedD.contains($0) }
            for xi in freeD {
                let x = D[xi]
                var best: Int?
                var bd = 0.5
                for (yi, y) in I.enumerated() where kind[yi] == nil {
                    let d = distance(x.k, y.k)
                    if d <= bd { bd = d; best = yi }
                }
                guard let best else { continue }
                freeD.removeAll { $0 == xi }
                let y = I[best]
                let sp = (x.strong.isEmpty || y.strong.isEmpty || x.strong == y.strong) && sameSpelling(x.k, y.k, x.w, y.w)
                kind[best] = sp ? "spell" : (!x.strong.isEmpty && x.strong == y.strong ? "gram" : "rep")
            }
            for (yi, y) in I.enumerated() where kind[yi] == nil {
                if freeD.isEmpty { kind[yi] = "add"; continue }
                let x = D[freeD.removeFirst()]
                let sp = (x.strong.isEmpty || y.strong.isEmpty || x.strong == y.strong) && sameSpelling(x.k, y.k, x.w, y.w)
                kind[yi] = sp ? "spell" : "rep"
            }
            for xi in freeD { out.append(Item(t: D[xi], k: "miss", ghost: true)) }
            for (yi, y) in I.enumerated() { out.append(Item(t: y, k: kind[yi] ?? "add")) }
            D = []
            I = []
        }
        var i = 0, j = 0
        while i < n || j < m {
            if i < n && j < m && base[i].k == other[j].k {
                flush()
                out.append(Item(t: other[j], k: "same"))
                i += 1
                j += 1
            } else if j < m && (i >= n || L[i][j + 1] >= L[i + 1][j]) {
                I.append(other[j])
                j += 1
            } else {
                D.append(base[i])
                i += 1
            }
        }
        flush()
        // порядок слов: добавленное слово, которое в этом же стихе числится пропавшим, — перестановка
        for x in out.indices where out[x].k == "add" {
            if let g = out.indices.first(where: { out[$0].k == "miss" && out[$0].ghost && out[$0].t.k == out[x].t.k }) {
                out[g].k = "move"
                out[x].k = "move"
            }
        }
        var counts = Dictionary(uniqueKeysWithValues: kinds.map { ($0, 0) })
        for x in out where x.k != "same" && !(x.ghost && x.k == "move") { counts[x.k, default: 0] += 1 }
        return Cmp(items: out, counts: counts)
    }

    struct Group: Identifiable {
        let sig: String
        let words: Words
        var ids: [String] = []
        var base = false
        var cmp: Cmp?
        var id: String { sig + ids.joined() }
    }

    static func verseGroups(_ table: [String: Any], _ c: Int, _ v: Int, _ baseId: String) -> [Group]? {
        guard let row = (table["v"] as? [String: Any])?["\(c):\(v)"] as? [Any] else { return nil }
        let eds = table["eds"] as? [String] ?? []
        let bi = eds.firstIndex(of: baseId) ?? 0
        let base = editionWords(row, bi)
        var groups: [Group] = []
        for i in eds.indices {
            let w = editionWords(row, i)
            let sig: String
            switch w {
            case .words(let l): sig = l.map(\.k).joined(separator: " ")
            case .absent: sig = "0"
            case .none: sig = "null"
            }
            if let g = groups.firstIndex(where: { $0.sig == sig }) { groups[g].ids.append(eds[i]) }
            else { groups.append(Group(sig: sig, words: w, ids: [eds[i]])) }
        }
        for g in groups.indices {
            groups[g].base = bi < eds.count && groups[g].ids.contains(eds[bi])
            if groups[g].base { continue }
            if case .words(let o) = groups[g].words, case .words(let b) = base { groups[g].cmp = compare(b, o) }
        }
        return groups
    }

    struct ChapterDiff: Identifiable {
        let v: Int
        var missingIn: [String] = [], addedIn: [String] = [], differ: [String] = []
        var id: Int { v }
    }

    static func chapterDiffs(_ table: [String: Any], _ c: Int, _ baseId: String) -> [ChapterDiff] {
        let eds = table["eds"] as? [String] ?? []
        let bi = eds.firstIndex(of: baseId) ?? 0
        var out: [ChapterDiff] = []
        for (ref, row) in (table["v"] as? [String: Any]) ?? [:] {
            let p = ref.split(separator: ":")
            guard p.count == 2, Int(p[0]) == c, let v = Int(p[1]), let row = row as? [Any] else { continue }
            let base = editionWords(row, bi)
            var d = ChapterDiff(v: v)
            for i in eds.indices where i != bi {
                switch (editionWords(row, i), base) {
                case (.words(let w), .words(let b)):
                    if compare(b, w).significant { d.differ.append(eds[i]) }
                case (.words, _): d.addedIn.append(eds[i])
                case (_, .words): d.missingIn.append(eds[i])
                default: break
                }
            }
            if !d.missingIn.isEmpty || !d.addedIn.isEmpty || !d.differ.isEmpty { out.append(d) }
        }
        return out.sorted { $0.v < $1.v }
    }
}

struct VariantsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let book: String
    let chapter: Int
    @State var verse: Int
    @State private var tab = "verse"
    @AppStorage("variantsBase") private var base = "stephanus1550"
    @State private var table: [String: Any]?
    @State private var failed = false
    @State private var legend = false

    private static let colors: [String: Color] = ["add": Color(hex: 0x3FA465), "miss": Color(hex: 0xD0453A), "rep": Color(hex: 0xF2A65A), "gram": Color(hex: 0x4F86D6), "move": Color(hex: 0x9A6BD6)]
    private static let alpha: [String: Double] = ["add": 0.26, "miss": 0.12, "rep": 0.38, "gram": 0.22, "move": 0.24]
    private static let tradColor: [String: Color] = ["tr": Color(hex: 0xC98A2B), "byz": Color(hex: 0x8A63C9), "crit": Color(hex: 0x2F8F83)]
    private static let tradShort: [String: String.LocalizationValue] = ["tr": "Textus Receptus", "byz": "Византийский", "crit": "Критический"]

    private func kindLabel(_ k: String) -> String {
        switch k {
        case "add": return String(localized: "добавлено")
        case "miss": return String(localized: "пропущено")
        case "rep": return String(localized: "другое слово")
        case "gram": return String(localized: "другая форма")
        case "move": return String(localized: "другой порядок")
        default: return String(localized: "написание")
        }
    }

    private func kindHint(_ k: String) -> String {
        switch k {
        case "add": return String(localized: "Слово есть в этом издании, но нет в том, с которым сравниваем.")
        case "miss": return String(localized: "Слова в этом издании нет — оно показано зачёркнутым на своём месте.")
        case "rep": return String(localized: "На этом месте другое слово.")
        case "gram": return String(localized: "То же слово в другой грамматической форме (число, время, падеж).")
        case "move": return String(localized: "Слово стоит в другом месте стиха.")
        default: return String(localized: "То же слово, другое написание: подвижное ν, элизия, написание имён.")
        }
    }

    private var baseId: String { Variants.bases.contains(base) ? base : "stephanus1550" }
    private var refLabel: String { "\(Books.info(book)?.name ?? book) \(chapter):\(verse)" }

    private func styled(_ text: String, _ k: String) -> AttributedString {
        var a = AttributedString(text)
        if k == "spell" {
            a.underlineStyle = Text.LineStyle(pattern: .dot, color: .secondary)
        } else if let c = Self.colors[k] {
            a.backgroundColor = c.opacity(Self.alpha[k] ?? 0.2)
            if k == "miss" {
                a.strikethroughStyle = Text.LineStyle(pattern: .solid, color: c)
                a.foregroundColor = .secondary
            }
        }
        return a
    }

    private func verseText(_ g: Variants.Group) -> Text {
        guard case .words(let words) = g.words else {
            if case .absent = g.words { return Text("Этого стиха нет в издании.").foregroundStyle(.secondary) }
            return Text("В издании нет стиха с таким номером.").foregroundStyle(.secondary)
        }
        guard let cmp = g.cmp else { return Text(verbatim: words.map(\.full).joined(separator: " ")) }
        var a = AttributedString()
        for (i, x) in cmp.items.enumerated() {
            if i > 0 { a += AttributedString(" ") }
            a += x.k == "same" ? AttributedString(x.t.full) : styled(x.ghost ? x.t.w : x.t.full, x.k)
        }
        return Text(a)
    }

    @ViewBuilder private func foot(_ g: Variants.Group) -> some View {
        if case .words = g.words {
            if g.base {
                Text("С этим изданием сравниваются остальные").font(.footnote).foregroundStyle(.secondary)
            } else if let cmp = g.cmp {
                let parts = Variants.kinds.filter { (cmp.counts[$0] ?? 0) > 0 }
                if parts.isEmpty {
                    Text("Отличий нет").font(.footnote).foregroundStyle(.secondary)
                } else {
                    FlowLayout(spacing: 6) {
                        ForEach(parts, id: \.self) { k in
                            Text(verbatim: "\(kindLabel(k)) \(cmp.counts[k] ?? 0)")
                                .font(.footnote)
                                .padding(.horizontal, 5)
                                .background(k == "spell" ? Color.primary.opacity(0.06) : (Self.colors[k] ?? .gray).opacity(Self.alpha[k] ?? 0.2), in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }
            } else {
                Text("Стих есть только здесь").font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func card(_ g: Variants.Group) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            FlowLayout(spacing: 5) {
                ForEach(g.ids, id: \.self) { id in
                    let e = Variants.ed(id)
                    Text(verbatim: e.label)
                        .font(.footnote.weight(.semibold))
                        .padding(.horizontal, 7).padding(.vertical, 1)
                        .background((Self.tradColor[e.trad] ?? .gray).opacity(0.2), in: Capsule())
                }
            }
            verseText(g).font(.system(size: 18, design: .serif)).lineSpacing(4)
            foot(g)
        }
        .padding(.vertical, 4)
        .listRowBackground(g.base ? Color.accentColor.opacity(0.08) : nil)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Picker("", selection: $tab) {
                        Text("Стих").tag("verse")
                        Text("Вся глава").tag("chapter")
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                Section {
                    Picker("", selection: $base) {
                        ForEach(Variants.bases, id: \.self) { id in
                            Text(String(localized: Self.tradShort[Variants.ed(id).trad] ?? "")).tag(id)
                        }
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } header: {
                    Text("Сравнивать с")
                } footer: {
                    Text("Образец — \(Variants.ed(baseId).label): остальные издания показаны отличиями от него.")
                }
                content
                Section {
                    ForEach(Array(howTo.enumerated()), id: \.offset) { i, s in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(verbatim: "\(i + 1).").foregroundStyle(Color.accentColor).fontWeight(.semibold)
                            Text(s).foregroundStyle(.secondary)
                        }
                        .font(.subheadline)
                    }
                } header: {
                    Text("Как пользоваться")
                } footer: {
                    Text("Сравниваются печатные издания греческого текста, а не рукописи и не переводы. Ударения, придыхания и знаки препинания не учитываются.")
                }
            }
            .navigationTitle("Разночтения")
            .navigationSubtitle(refLabel)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
        }
        .task {
            table = await Variants.load(book)
            failed = table == nil
        }
        .presentationDetents([.large])
    }

    private var howTo: [String] {
        [String(localized: "Верхняя карточка — образец. Остальные издания сравниваются с ним."),
         String(localized: "Издания с одинаковым текстом собраны в одну карточку: их названия — вверху карточки."),
         String(localized: "Цветом выделено, чем текст отличается от образца. Зачёркнуто — этого слова в издании нет."),
         String(localized: "«Сравнивать с» меняет образец. «Вся глава» показывает все стихи главы, где издания расходятся.")]
    }

    @ViewBuilder private var content: some View {
        if failed {
            Section { Text("Не удалось загрузить разночтения. Проверьте связь и откройте окно ещё раз.").foregroundStyle(.secondary) }
        } else if let table {
            if tab == "chapter" {
                chapterList(Variants.chapterDiffs(table, chapter, baseId))
            } else if let groups = Variants.verseGroups(table, chapter, verse, baseId) {
                verseSection(groups)
            } else {
                Section { Text("Этого стиха нет ни в одном из изданий.").foregroundStyle(.secondary) }
            }
        } else {
            Section { HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, 24) }
        }
    }

    @ViewBuilder private func chapterList(_ list: [Variants.ChapterDiff]) -> some View {
        Section {
            if list.isEmpty {
                Text("В этой главе издания не расходятся по существу.").foregroundStyle(.secondary)
            }
            ForEach(list) { x in
                Button {
                    verse = x.v
                    tab = "verse"
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: "\(Books.info(book)?.short ?? book) \(chapter):\(x.v)").fontWeight(.semibold)
                            Text(verbatim: diffLine(x)).font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                    }
                    .foregroundStyle(.primary)
                    .contentShape(Rectangle())
                }
            }
        }
    }

    private func diffLine(_ x: Variants.ChapterDiff) -> String {
        func abbr(_ ids: [String]) -> String { ids.map { Variants.ed($0).abbr }.joined(separator: ", ") }
        var parts: [String] = []
        if !x.missingIn.isEmpty { parts.append(String(localized: "Нет стиха: \(abbr(x.missingIn))")) }
        if !x.addedIn.isEmpty { parts.append(String(localized: "Есть только в: \(abbr(x.addedIn))")) }
        if !x.differ.isEmpty { parts.append(String(localized: "Другие слова: \(abbr(x.differ))")) }
        return parts.joined(separator: "; ")
    }

    @ViewBuilder private func verseSection(_ groups: [Variants.Group]) -> some View {
        Section {
            ForEach(groups) { card($0) }
        } footer: {
            let brackets = groups.contains { g in
                if case .words(let w) = g.words { return w.contains { $0.pre.contains("[") || $0.pre.contains("⟦") } }
                return false
            }
            if brackets { Text("Квадратные скобки [ ] и ⟦ ⟧ ставит сам издатель: эти слова он считает сомнительными.") }
        }
        Section {
            DisclosureGroup("Что означают цвета", isExpanded: $legend) {
                ForEach(Variants.kinds, id: \.self) { k in
                    Text(styled(kindLabel(k), k)) + Text(verbatim: " — \(kindHint(k))").foregroundStyle(.secondary)
                }
                .font(.subheadline)
            }
        }
    }
}

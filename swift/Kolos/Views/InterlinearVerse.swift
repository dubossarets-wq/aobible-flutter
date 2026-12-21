import SwiftUI
import UIKit

/// Стих подстрочного перевода (features.interlinear): каждое слово с разметкой — столбик «перевод / оригинал / номер Стронга»
/// (как во Flutter-версии). Слова без разметки идут столбиками из одной строки. Нажатие на столбик открывает слово,
/// двойное — любимый стих, долгое — выделение стиха.
struct InterlinearVerse: View {
    let verse: Verse
    let fontSize: CGFloat
    let fontFamily: String
    let fontWeight: Double
    /// Межстрочный интервал из настроек (1.45 — обычный): расстояние между строками столбиков
    var lineHeight: Double = 1.45
    let showNumber: Bool
    let numberColor: Color
    let textColor: Color
    let accent: Color
    let showGloss: Bool
    let showOrig: Bool
    let showStrong: Bool
    var favorite = false
    var xrefs = 0
    var illus = 0
    /// Глава стиха — для синхронной прокрутки (ключ привязки: глава × 1000 + стих)
    var chapter = 0
    /// Подкраска слова по его номеру в стихе (выбор части стиха, любимая часть)
    var mark: (Int) -> Color? = { _ in nil }
    var onTap: (URL?, Int) -> Void
    var onDouble: (Int) -> Void
    var onLong: (Int) -> Void
    /// Идёт выделение: двойное касание выключено — одиночное срабатывает сразу
    var selecting = false
    var views: VerseViews?

    @Environment(\.layoutDirection) private var outerDirection

    /// Иврит в стихе — слова идут справа налево (номер стиха тоже справа); без строки оригинала — слева направо,
    /// иначе русские слова читаются задом наперёд
    private var hebrew: Bool {
        showOrig && words().contains { $0.orig?.unicodeScalars.contains { (0x0590...0x05FF).contains($0.value) } == true }
    }

    private static let wordRe = try! NSRegularExpression(pattern: "[\\p{L}\\p{M}]+(?:[-’'][\\p{L}\\p{M}]+)*")
    private static let strongRe = try! NSRegularExpression(pattern: "^[GHgh]0*(\\d+)[a-z]?$")

    private struct Word: Identifiable {
        let id: Int
        let ti: Int
        let k: Int
        let gloss: String
        let orig: String?
        let strong: String?
        let italic: Bool
    }

    /// «H0430» → «430», «G976a» → «976»
    private static func strongNumber(_ key: String) -> String {
        let ns = key as NSString
        if let m = strongRe.firstMatch(in: key, range: NSRange(location: 0, length: ns.length)) {
            return ns.substring(with: m.range(at: 1))
        }
        return key
    }

    /// Разобранные стихи: разбор (Markup и поиск слов) — при каждой перестройке главы для каждого стиха, а при
    /// нескольких окнах глава строится целиком. Ключ — сам текст стиха
    private static var wordCache: [String: [Word]] = [:]

    private func words() -> [Word] { Self.words(verse.text) }

    private static func words(_ text: String) -> [Word] {
        if let w = wordCache[text] { return w }
        let out = parseWords(text)
        if wordCache.count > 1500 { wordCache = [:] }
        wordCache[text] = out
        return out
    }

    /// Вульгата: сверху латинское слово, под ним значение (у греческого слова без номера — обычный порядок)
    private static func origFirst(_ w: Word) -> Bool {
        w.strong == nil && w.orig.map { $0.range(of: "[\\u0370-\\u03FF\\u1F00-\\u1FFF]", options: .regularExpression) == nil } == true
    }

    /// Высота стиха при размере f и ширине width — та же раскладка столбиков, что в body, но без отрисовки
    /// (проигрыватель подбирает размер, при котором весь стих виден). Номер Стронга не считается
    static func height(_ text: String, num: Int, size f: CGFloat, width: CGFloat, family: String, weight: Double,
                       lineHeight: Double = 1.45, showGloss: Bool = true, showOrig: Bool = true) -> CGFloat {
        let gloss = ReadingFonts.uiFont(family, size: f, weight: weight)
        let small = ReadingFonts.uiFont(family, size: f * 0.78, weight: weight)
        func serif(_ s: CGFloat) -> UIFont {
            let base = UIFont.systemFont(ofSize: s)
            return base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: s) } ?? base
        }
        let bigSerif = serif(f), smallSerif = serif(f * 0.78)
        func w(_ s: String, _ font: UIFont) -> CGFloat { ceil((s as NSString).size(withAttributes: [.font: font]).width) }
        var items: [CGSize] = []
        let numFont = UIFont.systemFont(ofSize: f * 0.62, weight: .semibold)
        items.append(CGSize(width: w("\(num)", numFont) + 2, height: ceil(numFont.lineHeight)))
        for word in words(text) where showOrig || !["·", ""].contains(word.gloss.trimmingCharacters(in: .whitespaces)) {
            let first = origFirst(word)
            var rows: [(String, UIFont)] = []
            if first, showOrig, let o = word.orig { rows.append((o, bigSerif)) }
            if showGloss { rows.append((word.gloss == "·" ? " " : word.gloss, first ? small : gloss)) }
            if !first, showOrig, let o = word.orig { rows.append((o, smallSerif)) }
            guard !rows.isEmpty else { continue }
            let cw = rows.map { w($0.0, $0.1) }.max() ?? 0
            let ch: CGFloat = rows.reduce(CGFloat(0)) { $0 + ceil($1.1.lineHeight) } + CGFloat(rows.count - 1)
            items.append(CGSize(width: cw + 4, height: ch))
        }
        let hs: CGFloat = 6, vs = max(2, f * CGFloat(lineHeight - 1) * 1.1)
        var total: CGFloat = 0, lineW: CGFloat = 0, lineH: CGFloat = 0, lines = 0
        for s in items {
            let add = (lineW == 0 ? 0 : hs) + s.width
            if lineW > 0, lineW + add > width {
                total += lineH; lines += 1
                lineW = s.width; lineH = s.height
            } else {
                lineW += add; lineH = max(lineH, s.height)
            }
        }
        total += lineH; lines += 1
        return total + vs * CGFloat(lines - 1)
    }

    private static func parseWords(_ text: String) -> [Word] {
        var out: [Word] = []
        for (ti, t) in Markup.parse(text).enumerated() {
            if !t.strongs.isEmpty {
                out.append(Word(id: out.count, ti: ti, k: -1, gloss: t.text, orig: t.orig, strong: Self.strongNumber(t.strongs[0]), italic: t.italic))
            } else if let o = t.orig {
                // слово оригинала без номера Стронга (Вульгата): две строки — значение и латинское слово
                out.append(Word(id: out.count, ti: ti, k: -1, gloss: t.text, orig: o, strong: nil, italic: t.italic))
            } else {
                let ns = t.text as NSString
                var k = 0
                for m in wordRe.matches(in: t.text, range: NSRange(location: 0, length: ns.length)) {
                    out.append(Word(id: out.count, ti: ti, k: k, gloss: ns.substring(with: m.range), orig: nil, strong: nil, italic: t.italic))
                    k += 1
                }
            }
        }
        return out
    }

    private var glossFont: Font { ReadingFonts.font(fontFamily, size: fontSize, weight: fontWeight) }

    @ViewBuilder private func column(_ w: Word) -> some View {
        // Вульгата (латинский оригинал без номера Стронга): сверху латинское слово крупно, под ним русское значение;
        // остальные подстрочники — сверху перевод, под ним оригинал. Греческое слово без номера (у Винокурова в Ветхом
        // Завете такие есть) — обычная колонка
        let origFirst = w.strong == nil && w.orig.map { $0.range(of: "[\\u0370-\\u03FF\\u1F00-\\u1FFF]", options: .regularExpression) == nil } == true
        VStack(alignment: .leading, spacing: 1) {
            if origFirst, showOrig, let o = w.orig {
                Text(o)
                    .font(.system(size: fontSize, design: .serif))
                    .foregroundStyle(textColor)
            }
            if showGloss {
                // слово-прочерк «·» — сверху пусто (высота строки остаётся)
                Text(w.gloss == "·" ? " " : w.gloss)
                    .font(origFirst ? ReadingFonts.font(fontFamily, size: fontSize * 0.78, weight: fontWeight) : glossFont)
                    .italic(w.italic)
                    .foregroundStyle(origFirst ? textColor.opacity(0.75) : textColor)
            }
            if !origFirst, showOrig, let o = w.orig {
                Text(o)
                    .font(.system(size: fontSize * 0.78, design: .serif))
                    .foregroundStyle(textColor.opacity(0.75))
            }
            if showStrong, let s = w.strong {
                Text(s)
                    .font(.system(size: max(9, fontSize * 0.55), weight: .medium, design: .monospaced))
                    .foregroundStyle(accent)
            }
        }
        .fixedSize()
        .padding(.horizontal, 2)
        .background(mark(w.id).map { c in RoundedRectangle(cornerRadius: 4, style: .continuous).fill(c) })
        .contentShape(Rectangle())
        // двойное касание объявлено первым: одиночное (окно слова) ждёт, не будет ли второго, —
        // иначе словари открывались сразу и двойное «в любимые» не срабатывало
        .gesture(TapGesture(count: 2).onEnded { onDouble(verse.num) }, including: selecting ? .subviews : .all)
        .onTapGesture {
            onTap(URL(string: "aobword:\(verse.num),\(w.ti),\(w.k)"), verse.num)
        }
    }

    var body: some View {
        // при обычном интервале (1.45) — около 10 пт, как было; больше интервал — дальше строки друг от друга
        InterlinearFlow(hSpacing: 6, vSpacing: max(2, fontSize * CGFloat(lineHeight - 1) * 1.1)) {
            if showNumber {
                Text("\(verse.num)")
                    .font(.system(size: fontSize * 0.62, weight: .semibold))
                    .foregroundStyle(numberColor)
                    .padding(.trailing, 2)
                    .onTapGesture { onTap(URL(string: "aobverse:\(verse.num)"), verse.num) }
            }
            if favorite {
                Text("♥").font(.system(size: fontSize * 0.62)).foregroundStyle(Color(hex: 0xd9475e))
            }
            ForEach(words().filter { showOrig || showStrong || !["·", ""].contains($0.gloss.trimmingCharacters(in: .whitespaces)) }) { column($0) }
            if xrefs > 0 {
                Text("⇅\(xrefs)")
                    .font(.system(size: fontSize * 0.62, weight: .medium))
                    .foregroundStyle(accent)
                    .onTapGesture { onTap(URL(string: "aobxref:\(verse.num)"), verse.num) }
            }
            if illus > 0 {
                // тот же значок, что в обычном тексте: символ «фото» и число, цвета акцента (не эмодзи)
                (Text(Image(systemName: "photo")).font(.system(size: fontSize * 0.6, weight: .semibold))
                    + Text("\(illus)").font(.system(size: fontSize * 0.62, weight: .medium)))
                    .foregroundStyle(accent)
                    .onTapGesture { onTap(URL(string: "aobillus:\(verse.num)"), verse.num) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(VerseAnchor(verse: chapter * 1000 + verse.num, views: views))
        .contentShape(Rectangle())
        .gesture(TapGesture(count: 2).onEnded { onDouble(verse.num) }, including: selecting ? .subviews : .all)
        .onTapGesture { onTap(nil, verse.num) }
        .onLongPressGesture(minimumDuration: 0.25) { onLong(verse.num) }
        // раскладку столбиков SwiftUI при этом отражает сам
        .environment(\.layoutDirection, hebrew ? .rightToLeft : outerDirection)
    }
}

/// Перенос по строкам: столбики идут слева направо и переходят на следующую строку, строка — по верхнему краю
struct InterlinearFlow: Layout {
    var hSpacing: CGFloat
    var vSpacing: CGFloat

    struct Line {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// Раскладка по строкам для последней ширины: размер и размещение спрашивают её подряд — не мерить слова дважды
    struct Cache {
        var width: CGFloat = -1
        var lines: [Line] = []
    }

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }

    private func lines(_ subviews: Subviews, _ maxWidth: CGFloat, _ cache: inout Cache) -> [Line] {
        if cache.width == maxWidth { return cache.lines }
        let out = measure(subviews, maxWidth)
        cache.width = maxWidth
        cache.lines = out
        return out
    }

    private func measure(_ subviews: Subviews, _ maxWidth: CGFloat) -> [Line] {
        var out: [Line] = [Line()]
        for (i, s) in subviews.enumerated() {
            let size = s.sizeThatFits(.unspecified)
            let add = (out[out.count - 1].items.isEmpty ? 0 : hSpacing) + size.width
            if out[out.count - 1].width + add > maxWidth, !out[out.count - 1].items.isEmpty {
                out.append(Line())
            }
            var l = out[out.count - 1]
            l.width += (l.items.isEmpty ? 0 : hSpacing) + size.width
            l.height = max(l.height, size.height)
            l.items.append((i, size))
            out[out.count - 1] = l
        }
        return out
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let maxW = proposal.width ?? .infinity
        let ls = lines(subviews, maxW, &cache)
        let h = ls.reduce(0) { $0 + $1.height } + vSpacing * CGFloat(max(0, ls.count - 1))
        let w = maxW.isFinite ? maxW : (ls.map { $0.width }.max() ?? 0)
        return CGSize(width: w, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        var y = bounds.minY
        for line in lines(subviews, bounds.width, &cache) {
            var x = bounds.minX
            for it in line.items {
                subviews[it.index].place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(it.size))
                x += it.size.width + hSpacing
            }
            y += line.height + vSpacing
        }
    }
}

/// Невидимая точка привязки стиха: по ней синхронная прокрутка узнаёт положение верха стиха
struct VerseAnchor: UIViewRepresentable {
    let verse: Int
    var views: VerseViews?

    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.isUserInteractionEnabled = false
        v.backgroundColor = .clear
        views?.addAnchor(verse, v)
        return v
    }

    func updateUIView(_ uiView: UIView, context: Context) {}
}

/// Панель подстрочника под шапкой: что показывать в столбике (перевод, оригинал, номер Стронга) и «Свернуть»
struct InterlinearBar: View {
    /// Высота панели вместе с отступом снизу; compact — при нескольких окнах (плашки по 30, как кнопки компактной шапки)
    static func height(_ compact: Bool) -> CGFloat { compact ? 36 : 46 }
    var compact = false
    /// Третья строка столбика — номер Стронга; nil — третьей строки нет (Вульгата: только значение и латинское слово)
    var third: LocalizedStringKey? = "Стронг"
    /// Плавное скрытие и показ панели: лёгкая пружина без отскока
    static let motion = Animation.spring(response: 0.38, dampingFraction: 0.88)
    @AppStorage("ilGloss") private var gloss = true
    @AppStorage("ilOrig") private var orig = true
    @AppStorage("ilStrong") private var strong = true
    @Environment(\.readerPalette) private var pal

    private func toggle(_ b: Binding<Bool>) {
        // последнюю включённую часть выключить нельзя (у Вульгаты строки «Стронг» нет — она не в счёт)
        if b.wrappedValue && [gloss, orig, third != nil && strong].filter({ $0 }).count == 1 { return }
        b.wrappedValue.toggle()
    }

    /// Отдельная плашка высотой 40, как кнопки шапки; включённая — подкрашена цветом акцента
    private func part(_ title: LocalizedStringKey, _ b: Binding<Bool>) -> some View {
        Button { toggle(b) } label: {
            Text(title)
                .font((compact ? Font.footnote : Font.subheadline).weight(.semibold))
                .foregroundStyle(b.wrappedValue ? pal.accent : pal.muted)
                .padding(.horizontal, compact ? 11 : 14)
                .frame(height: compact ? 30 : 40)
                .contentShape(Capsule())
                .glassEffect(.regular.tint(b.wrappedValue ? pal.accent.opacity(0.18) : nil).interactive(), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        HStack(spacing: compact ? 6 : 8) {
            // три стеклянные плашки — одним контейнером: система рисует стекло за один проход (рекомендация Apple),
            // при прокрутке текста под панелью меньше работы на кадр
            GlassEffectContainer(spacing: compact ? 6 : 8) {
                HStack(spacing: compact ? 6 : 8) {
                    part("Перевод", $gloss)
                    part("Оригинал", $orig)
                    if let third { part(third, $strong) }
                }
            }
            Spacer(minLength: 4)
            // место кнопки «свернуть»; сама кнопка общая с шапкой (PaneView.ilToggle) — она переезжает и меняет иконку
            Color.clear.frame(width: compact ? 30 : 40, height: compact ? 30 : 40)
        }
        .padding(.horizontal, compact ? 12 : 20)
        .padding(.bottom, 6)
        .frame(height: Self.height(compact))
    }
}

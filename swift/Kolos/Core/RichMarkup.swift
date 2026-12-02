import SwiftUI
import UIKit

/// Оформление своего текста и заметок в проповеди. В файле хранится обычный текст с метками:
/// **жирный**, *курсив*, __подчёркнутый__, ==выделенный цветом==; списки — строки, начинающиеся с «• » или «1. ».
/// Метки не пересекают строки (на каждой строке своя пара), поэтому старые тексты с «**» и «*» читаются как прежде.
enum RichMarkup {
    struct Style: Equatable {
        var bold = false
        var italic = false
        var underline = false
        var mark = false
    }

    enum ListKind { case bullet, number }

    /// Метки по порядку проверки: «**» раньше «*»
    private static let markers: [(String, WritableKeyPath<Style, Bool>)] = [
        ("**", \.bold), ("__", \.underline), ("==", \.mark), ("*", \.italic),
    ]

    /// Цвет выделения текста (маркер)
    static let highlight = UIColor { t in
        UIColor.systemYellow.withAlphaComponent(t.userInterfaceStyle == .dark ? 0.42 : 0.6)
    }

    // MARK: разбор

    /// Метка «открывает» оформление, только если дальше в этой же строке есть парная; иначе это обычный символ
    private static func hasLater(_ chars: [Character], from: Int, _ m: [Character]) -> Bool {
        var i = from
        while i + m.count <= chars.count {
            if chars[i] == "\n" { return false }
            if Array(chars[i..<i + m.count]) == m { return true }
            i += 1
        }
        return false
    }

    static func segments(_ text: String) -> [(String, Style)] {
        let chars = Array(text)
        var out: [(String, Style)] = []
        var style = Style()
        var buf = ""
        var i = 0
        func flush() {
            if !buf.isEmpty { out.append((buf, style)); buf = "" }
        }
        while i < chars.count {
            if chars[i] == "\n" {
                // оформление не переходит на новую строку
                buf.append("\n")
                flush()
                style = Style()
                i += 1
                continue
            }
            var matched = false
            for (m, kp) in markers {
                let mc = Array(m)
                guard i + mc.count <= chars.count, Array(chars[i..<i + mc.count]) == mc else { continue }
                let active = style[keyPath: kp]
                if active || hasLater(chars, from: i + mc.count, mc) {
                    flush()
                    style[keyPath: kp].toggle()
                    i += mc.count
                    matched = true
                    break
                }
            }
            if !matched {
                buf.append(chars[i])
                i += 1
            }
        }
        flush()
        return out
    }

    // MARK: показ (SwiftUI)

    static func attributed(_ text: String) -> AttributedString {
        var out = AttributedString()
        for (t, st) in segments(text) {
            var s = AttributedString(t)
            var intent: InlinePresentationIntent = []
            if st.bold { intent.insert(.stronglyEmphasized) }
            if st.italic { intent.insert(.emphasized) }
            if !intent.isEmpty { s.inlinePresentationIntent = intent }
            if st.underline { s.underlineStyle = .single }
            if st.mark { s.backgroundColor = Color(uiColor: highlight) }
            out += s
        }
        return out
    }

    // MARK: редактор (UIKit)

    static func font(_ size: CGFloat, _ st: Style) -> UIFont {
        let base = UIFont.systemFont(ofSize: size)
        var traits: UIFontDescriptor.SymbolicTraits = []
        if st.bold { traits.insert(.traitBold) }
        if st.italic { traits.insert(.traitItalic) }
        guard !traits.isEmpty, let d = base.fontDescriptor.withSymbolicTraits(traits) else { return base }
        return UIFont(descriptor: d, size: size)
    }

    static func attrs(_ st: Style, size: CGFloat) -> [NSAttributedString.Key: Any] {
        let para = NSMutableParagraphStyle()
        para.lineSpacing = 3
        var a: [NSAttributedString.Key: Any] = [
            .font: font(size, st),
            .foregroundColor: UIColor.label,
            .paragraphStyle: para,
        ]
        if st.underline { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if st.mark { a[.backgroundColor] = highlight }
        return a
    }

    static func style(of a: [NSAttributedString.Key: Any]) -> Style {
        var st = Style()
        if let f = a[.font] as? UIFont {
            let t = f.fontDescriptor.symbolicTraits
            st.bold = t.contains(.traitBold)
            st.italic = t.contains(.traitItalic)
        }
        st.underline = ((a[.underlineStyle] as? Int) ?? 0) != 0
        st.mark = a[.backgroundColor] != nil
        return st
    }

    static func nsAttributed(_ text: String, size: CGFloat) -> NSAttributedString {
        let out = NSMutableAttributedString()
        for (t, st) in segments(text) {
            out.append(NSAttributedString(string: t, attributes: attrs(st, size: size)))
        }
        return out
    }

    /// Обратно в текст с метками. Метки ставятся только там, где оформление меняется (переключатели), и
    /// закрываются в конце каждой строки: так соседние куски не дают двусмысленных «*a****b***»
    static func serialize(_ a: NSAttributedString) -> String {
        var out = ""
        var cur = Style()
        func toggles(to st: Style) -> String {
            var m = ""
            // порядок: закрываем курсив раньше жирного, открываем жирный раньше курсива — «***» читается однозначно
            if cur.italic && !st.italic { m += "*" }
            if cur.bold != st.bold { m += "**" }
            if cur.underline != st.underline { m += "__" }
            if cur.mark != st.mark { m += "==" }
            if !cur.italic && st.italic { m += "*" }
            cur = st
            return m
        }
        a.enumerateAttributes(in: NSRange(location: 0, length: a.length)) { attrs, range, _ in
            let s = (a.string as NSString).substring(with: range)
            let st = style(of: attrs)
            for (i, line) in s.components(separatedBy: "\n").enumerated() {
                if i > 0 {
                    out += toggles(to: Style()) + "\n"
                }
                if !line.isEmpty { out += toggles(to: st) + line }
            }
        }
        out += toggles(to: Style())
        return out
    }

    // MARK: списки

    /// Начало строки-списка: вид, длина метки (в UTF-16) и номер
    static func listPrefix(_ line: String) -> (kind: ListKind, length: Int, number: Int)? {
        if line.hasPrefix("• ") { return (.bullet, 2, 0) }
        var digits = 0
        for ch in line {
            if ch.isASCII && ch.isNumber { digits += 1 } else { break }
        }
        if digits > 0, digits < 4, line.dropFirst(digits).hasPrefix(". ") {
            return (.number, digits + 2, Int(line.prefix(digits)) ?? 1)
        }
        return nil
    }

    // MARK: PDF

    /// HTML одной строки с оформлением
    static func html(_ line: String, escape: (String) -> String) -> String {
        var out = ""
        for (t, st) in segments(line) {
            var h = escape(t)
            if st.italic { h = "<i>" + h + "</i>" }
            if st.bold { h = "<b>" + h + "</b>" }
            if st.underline { h = "<u>" + h + "</u>" }
            if st.mark { h = "<mark>" + h + "</mark>" }
            out += h
        }
        return out
    }
}

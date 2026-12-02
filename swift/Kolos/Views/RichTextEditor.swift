import SwiftUI
import UIKit

/// Что нажали на панели форматирования над клавиатурой
enum FormatAction { case bold, italic, underline, mark, bullet, number, dismiss }

/// Состояние панели: какие кнопки сейчас «горят» (по выделению или месту курсора)
@MainActor
final class FormatBarModel: ObservableObject {
    @Published var style = RichMarkup.Style()
    @Published var list: RichMarkup.ListKind?
    /// Стих Библии: без кнопок списков
    var formatOnly = false
    var onAction: (FormatAction) -> Void = { _ in }
}

/// Панель над клавиатурой — как в «Заметках» iOS 26: стеклянная капсула (Liquid Glass) высотой 45 pt с полями 8 pt
/// от краёв экрана, пружинит под пальцем; значки 20 pt, шаг 58 pt; кнопки прокручиваются вбок, если не помещаются.
/// Жирный, курсив, подчёркнутый, выделение цветом, маркированный и нумерованный список, скрыть клавиатуру
struct FormatBar: View {
    @ObservedObject var model: FormatBarModel
    /// Под стихом в проповеди (как меню стиха в тексте Библии): шириной с блок, значок и подпись
    var inline = false

    static let height: CGFloat = 45
    static let side: CGFloat = 8

    private func button(_ icon: String, on: Bool, _ action: FormatAction, label: LocalizedStringKey) -> some View {
        Button { model.onAction(action) } label: {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(on ? Color.accentColor : Color.primary)
                .frame(width: 58, height: Self.height)
                .background {
                    if on { Capsule().fill(Color.accentColor.opacity(0.16)).frame(width: 46, height: 34) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Кнопка панели под стихом: значок 20 и подпись 10, как у меню стиха в тексте Библии
    private func inlineButton(_ icon: String, _ title: LocalizedStringKey, on: Bool, _ action: FormatAction) -> some View {
        Button { model.onAction(action) } label: {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 20)).frame(height: 24)
                Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundStyle(on ? Color.accentColor : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 50)
            .background {
                if on { Capsule().fill(Color.accentColor.opacity(0.16)).padding(.vertical, 4) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        if inline {
            HStack(spacing: 4) {
                inlineButton("bold", "Жирный", on: model.style.bold, .bold)
                inlineButton("italic", "Курсив", on: model.style.italic, .italic)
                inlineButton("underline", "Подчеркнуть", on: model.style.underline, .underline)
                inlineButton("highlighter", "Маркер", on: model.style.mark, .mark)
                inlineButton("checkmark", "Готово", on: false, .dismiss)
            }
            .padding(.horizontal, 6)
            .glassEffect(.regular.interactive(), in: Capsule())
        } else {
            keyboardBar
        }
    }

    private var keyboardBar: some View {
        GlassEffectContainer {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    button("bold", on: model.style.bold, .bold, label: "Жирный")
                    button("italic", on: model.style.italic, .italic, label: "Курсив")
                    button("underline", on: model.style.underline, .underline, label: "Подчёркнутый")
                    button("highlighter", on: model.style.mark, .mark, label: "Выделить цветом")
                    if !model.formatOnly {
                        button("list.bullet", on: model.list == .bullet, .bullet, label: "Маркированный список")
                        button("list.number", on: model.list == .number, .number, label: "Нумерованный список")
                    }
                    button(model.formatOnly ? "checkmark" : "keyboard.chevron.compact.down", on: false, .dismiss,
                           label: model.formatOnly ? "Готово" : "Скрыть клавиатуру")
                }
                .padding(.horizontal, 4)
            }
            .frame(height: Self.height)
            .clipShape(Capsule())
            .glassEffect(.regular.interactive(), in: Capsule())
        }
        .padding(.horizontal, Self.side)
        .padding(.top, 4)
        .padding(.bottom, 6)
    }
}

/// Поле ввода для своего текста и заметок: оформление видно сразу, над клавиатурой — панель форматирования.
/// Наружу уходит текст с метками (см. RichMarkup)
struct RichTextEditor: UIViewRepresentable {
    let text: String
    let size: CGFloat
    let placeholder: String
    var autofocus = false
    /// Только оформление (стих Библии): текст не меняется, клавиатуры нет — над экраном одна панель, без списков
    var formatOnly = false
    /// Общая панель под блоком (стих в проповеди): тогда над клавиатурой своей панели нет
    var barModel: FormatBarModel?
    let onChange: (String) -> Void
    let onEnd: () -> Void
    /// Поле получило фокус (карточку в это время нельзя поднять долгим нажатием — оно выделяет слова)
    var onBegin: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.backgroundColor = .clear
        tv.isScrollEnabled = false
        tv.textContainerInset = .zero
        tv.textContainer.lineFragmentPadding = 0
        tv.delegate = context.coordinator
        tv.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        if formatOnly {
            // вместо клавиатуры — пусто: остаётся только панель форматирования
            tv.inputView = UIView(frame: .zero)
            tv.autocorrectionType = .no
            tv.spellCheckingType = .no
            context.coordinator.model.formatOnly = true
        }
        context.coordinator.attach(tv, placeholder: placeholder)
        context.coordinator.load(text, size: size)
        if autofocus {
            DispatchQueue.main.async {
                tv.becomeFirstResponder()
                // курсор — в конец текста
                tv.selectedRange = NSRange(location: tv.textStorage.length, length: 0)
            }
        }
        return tv
    }

    func updateUIView(_ tv: UITextView, context: Context) {
        let c = context.coordinator
        c.parent = self
        // текст изменили снаружи (отмена, возврат) или поменялся масштаб — перечитываем
        if text != c.lastText || size != c.size { c.load(text, size: size) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView tv: UITextView, context: Context) -> CGSize? {
        let w = proposal.width ?? 320
        let h = tv.sizeThatFits(CGSize(width: w, height: .greatestFiniteMagnitude)).height
        return CGSize(width: w, height: max(h, ceil(size * 1.3)))
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        var parent: RichTextEditor
        weak var tv: UITextView?
        var lastText = ""
        var size: CGFloat = 17
        let model: FormatBarModel
        private let placeholderLabel = UILabel()
        private var host: UIHostingController<FormatBar>?

        init(_ p: RichTextEditor) {
            parent = p
            model = p.barModel ?? FormatBarModel()
            super.init()
            model.onAction = { [weak self] a in self?.perform(a) }
        }

        func attach(_ tv: UITextView, placeholder: String) {
            self.tv = tv
            placeholderLabel.text = placeholder
            placeholderLabel.textColor = .placeholderText
            placeholderLabel.numberOfLines = 0
            placeholderLabel.translatesAutoresizingMaskIntoConstraints = false
            tv.addSubview(placeholderLabel)
            NSLayoutConstraint.activate([
                placeholderLabel.topAnchor.constraint(equalTo: tv.topAnchor),
                placeholderLabel.leadingAnchor.constraint(equalTo: tv.leadingAnchor),
                placeholderLabel.widthAnchor.constraint(equalTo: tv.widthAnchor),
            ])
            // панель под блоком (стих) — своя, вне клавиатуры
            guard parent.barModel == nil else { return }
            let h = UIHostingController(rootView: FormatBar(model: model))
            h.view.backgroundColor = .clear
            h.view.frame = CGRect(x: 0, y: 0, width: 400, height: FormatBar.height + 10)
            h.view.autoresizingMask = [.flexibleWidth]
            host = h
            tv.inputAccessoryView = h.view
        }

        private var baseAttrs: [NSAttributedString.Key: Any] { RichMarkup.attrs(RichMarkup.Style(), size: size) }

        func load(_ t: String, size: CGFloat) {
            self.size = size
            lastText = t
            guard let tv else { return }
            let sel = tv.selectedRange
            tv.attributedText = RichMarkup.nsAttributed(t, size: size)
            tv.typingAttributes = baseAttrs
            placeholderLabel.font = UIFont.systemFont(ofSize: size)
            if sel.location + sel.length <= tv.textStorage.length { tv.selectedRange = sel }
            updateState()
        }

        // MARK: состояние панели

        private func allStyle(in r: NSRange) -> RichMarkup.Style {
            guard let tv else { return RichMarkup.Style() }
            var st = RichMarkup.Style(bold: true, italic: true, underline: true, mark: true)
            tv.textStorage.enumerateAttributes(in: r) { a, _, _ in
                let s = RichMarkup.style(of: a)
                st.bold = st.bold && s.bold
                st.italic = st.italic && s.italic
                st.underline = st.underline && s.underline
                st.mark = st.mark && s.mark
            }
            return st
        }

        func updateState() {
            guard let tv else { return }
            placeholderLabel.isHidden = tv.textStorage.length > 0
            let r = tv.selectedRange
            model.style = r.length == 0 ? RichMarkup.style(of: tv.typingAttributes) : allStyle(in: r)
            let ns = tv.textStorage.string as NSString
            let p = ns.paragraphRange(for: NSRange(location: min(r.location, ns.length), length: 0))
            let line = ns.substring(with: p).trimmingCharacters(in: .newlines)
            model.list = RichMarkup.listPrefix(line)?.kind
        }

        private func emit() {
            guard let tv else { return }
            let s = RichMarkup.serialize(tv.textStorage)
            lastText = s
            parent.onChange(s)
            updateState()
            scrollCaret()
        }

        /// Курсор не прячется под клавиатурой: колонка блоков прокручивается к нему
        private func scrollCaret() {
            guard let tv, let end = tv.selectedTextRange?.end else { return }
            var v: UIView? = tv.superview
            while let cur = v, !(cur is UIScrollView) { v = cur.superview }
            guard let sv = v as? UIScrollView else { return }
            let r = tv.convert(tv.caretRect(for: end), to: sv)
            sv.scrollRectToVisible(r.insetBy(dx: 0, dy: -28), animated: false)
        }

        // MARK: делегат

        func textViewDidChange(_ tv: UITextView) { emit() }

        func textViewDidChangeSelection(_ tv: UITextView) { updateState() }

        func textViewDidBeginEditing(_ tv: UITextView) { parent.onBegin() }

        func textViewDidEndEditing(_ tv: UITextView) { parent.onEnd() }

        /// Enter в списке: следующая строка получает «• » или следующий номер; Enter на пустом пункте — выход из списка
        func textView(_ tv: UITextView, shouldChangeTextIn range: NSRange, replacementText t: String) -> Bool {
            // стих Библии — только оформление, текст не правится
            if parent.formatOnly { return false }
            guard t == "\n", range.length == 0 else { return true }
            let ns = tv.textStorage.string as NSString
            let p = ns.paragraphRange(for: NSRange(location: range.location, length: 0))
            let line = ns.substring(with: p).trimmingCharacters(in: .newlines)
            guard let info = RichMarkup.listPrefix(line), range.location >= p.location + info.length else { return true }
            let rest = String(line.dropFirst(info.length)).trimmingCharacters(in: .whitespaces)
            if rest.isEmpty {
                tv.textStorage.replaceCharacters(in: NSRange(location: p.location, length: info.length), with: "")
                tv.selectedRange = NSRange(location: p.location, length: 0)
                emit()
                return false
            }
            let next = info.kind == .bullet ? "• " : "\(info.number + 1). "
            let saved = tv.typingAttributes
            tv.textStorage.replaceCharacters(in: range, with: NSAttributedString(string: "\n" + next, attributes: baseAttrs))
            tv.selectedRange = NSRange(location: range.location + 1 + (next as NSString).length, length: 0)
            tv.typingAttributes = saved
            emit()
            return false
        }

        // MARK: действия панели

        private func perform(_ a: FormatAction) {
            switch a {
            case .bold: toggle(\.bold)
            case .italic: toggle(\.italic)
            case .underline: toggle(\.underline)
            case .mark: toggle(\.mark)
            case .bullet: toggleList(.bullet)
            case .number: toggleList(.number)
            case .dismiss: tv?.resignFirstResponder()
            }
        }

        /// Выделение — оформляется целиком (если оно уже везде есть — снимается); без выделения — для следующих букв
        private func toggle(_ kp: WritableKeyPath<RichMarkup.Style, Bool>) {
            guard let tv else { return }
            let r = tv.selectedRange
            if r.length == 0 {
                var st = RichMarkup.style(of: tv.typingAttributes)
                st[keyPath: kp].toggle()
                tv.typingAttributes = RichMarkup.attrs(st, size: size)
                model.style = st
                return
            }
            let on = !allStyle(in: r)[keyPath: kp]
            var runs: [(NSRange, RichMarkup.Style)] = []
            tv.textStorage.enumerateAttributes(in: r) { a, range, _ in
                var st = RichMarkup.style(of: a)
                st[keyPath: kp] = on
                runs.append((range, st))
            }
            tv.textStorage.beginEditing()
            for (range, st) in runs { tv.textStorage.setAttributes(RichMarkup.attrs(st, size: size), range: range) }
            tv.textStorage.endEditing()
            tv.selectedRange = r
            emit()
        }

        /// Список: строки выделения получают метку (или теряют, если уже все такие); номера идут по порядку
        private func toggleList(_ kind: RichMarkup.ListKind) {
            guard let tv else { return }
            let ns = tv.textStorage.string as NSString
            let sel = tv.selectedRange
            let whole = ns.paragraphRange(for: sel)
            var ranges: [NSRange] = []
            var loc = whole.location
            while loc < whole.location + whole.length {
                let p = ns.paragraphRange(for: NSRange(location: loc, length: 0))
                ranges.append(p)
                loc = p.location + p.length
            }
            if ranges.isEmpty { ranges = [NSRange(location: sel.location, length: 0)] }
            let lines = ranges.map { ns.substring(with: $0).trimmingCharacters(in: .newlines) }
            let allSame = lines.allSatisfy { RichMarkup.listPrefix($0)?.kind == kind }
            var delta = 0
            for i in ranges.indices.reversed() {
                let old = RichMarkup.listPrefix(lines[i])?.length ?? 0
                let new = allSame ? "" : (kind == .bullet ? "• " : "\(i + 1). ")
                tv.textStorage.replaceCharacters(
                    in: NSRange(location: ranges[i].location, length: old),
                    with: NSAttributedString(string: new, attributes: baseAttrs)
                )
                delta += (new as NSString).length - old
            }
            // курсор — в конец последней затронутой строки
            let after = tv.textStorage.string as NSString
            var end = min(whole.location + whole.length + delta, after.length)
            if end > 0, end <= after.length, after.character(at: end - 1) == 10 { end -= 1 }
            tv.selectedRange = NSRange(location: max(0, end), length: 0)
            tv.typingAttributes = baseAttrs
            emit()
        }
    }
}

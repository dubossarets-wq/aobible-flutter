import SwiftUI
import UniformTypeIdentifiers

/// «Главная» — первый пункт нижнего меню: крупные блоки для быстрого перехода (на экране — около пяти).
/// Сверху — приветствие и чтение с того места, где остановились, дальше разделы. Порядок разделов меняется
/// перетаскиванием: зажать блок и потянуть (сохраняется в homeOrder)
struct HomeView: View {
    @EnvironmentObject private var panes: PanesStore
    @EnvironmentObject private var store: ModuleStore
    @Environment(\.openVerse) private var openVerse
    @Environment(\.colorScheme) private var scheme

    @AppStorage("homeOrder") private var orderRaw = ""
    @State private var order: [String] = []
    /// Какой блок сейчас тянут (его место в списке приглушено)
    @State private var dragging: String?

    struct Block: Identifiable {
        let id: String
        let title: LocalizedStringKey
        let subtitle: LocalizedStringKey
        let symbol: String
        let colors: [Color]
    }

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r, green: g, blue: b) }

    static let all: [Block] = [
        Block(id: "plans", title: "Планы", subtitle: "Читать Библию по плану", symbol: "calendar",
              colors: [rgb(0.27, 0.74, 0.50), rgb(0.12, 0.52, 0.38), rgb(0.05, 0.36, 0.30)]),
        Block(id: "saved", title: "Закладки", subtitle: "Закладки, выделения и заметки", symbol: "heart.fill",
              colors: [rgb(1.00, 0.45, 0.45), rgb(0.86, 0.25, 0.30), rgb(0.64, 0.13, 0.24)]),
        Block(id: "guide", title: "Путеводитель", subtitle: "Темы и места Писания", symbol: "signpost.right.fill",
              colors: [rgb(1.00, 0.70, 0.28), rgb(0.95, 0.47, 0.15), rgb(0.78, 0.30, 0.10)]),
        Block(id: "symphony", title: "Симфония", subtitle: "Где встречается слово", symbol: "text.magnifyingglass",
              colors: [rgb(0.52, 0.50, 1.00), rgb(0.35, 0.30, 0.86), rgb(0.22, 0.16, 0.62)]),
        Block(id: "dictionary", title: "Словарь", subtitle: "Слова оригинала и номера Стронга", symbol: "character.book.closed.fill",
              colors: [rgb(0.22, 0.76, 0.72), rgb(0.10, 0.55, 0.56), rgb(0.05, 0.38, 0.42)]),
        Block(id: "manuscripts", title: "Рукописи", subtitle: "Древние списки Писания", symbol: "scroll.fill",
              colors: [rgb(0.80, 0.62, 0.42), rgb(0.62, 0.43, 0.26), rgb(0.44, 0.29, 0.17)]),
        Block(id: "maps", title: "Карты", subtitle: "Библейские земли и города", symbol: "map.fill",
              colors: [rgb(0.34, 0.68, 1.00), rgb(0.18, 0.47, 0.86), rgb(0.10, 0.31, 0.64)]),
        Block(id: "sermons", title: "Проповеди", subtitle: "Подготовка проповедей", symbol: "doc.text.fill",
              colors: [rgb(0.96, 0.42, 0.62), rgb(0.80, 0.24, 0.46), rgb(0.58, 0.14, 0.36)]),
        Block(id: "audio", title: "Аудио", subtitle: "Слушать Библию", symbol: "waveform",
              colors: [rgb(0.80, 0.42, 0.98), rgb(0.60, 0.25, 0.84), rgb(0.40, 0.14, 0.62)]),
    ]
    static let defaultOrder = all.map(\.id)

    /// Сохранённый порядок: неизвестное отбрасывается, новые разделы — в конец
    private static func parse(_ raw: String) -> [String] {
        var seen = Set<String>()
        var out = raw.split(separator: ",").map(String.init).filter { defaultOrder.contains($0) && seen.insert($0).inserted }
        out += defaultOrder.filter { !seen.contains($0) }
        return out
    }

    private var blocks: [Block] { order.compactMap { id in Self.all.first { $0.id == id } } }

    var body: some View {
        GeometryReader { geo in
            // высота блока: на экране помещается около пяти (вместе с отступами)
            let h = max(92, min(140, (geo.size.height - 40) / 5.4 - 12))
            ScrollView {
                VStack(spacing: 12) {
                    header
                    reading(h)
                    ForEach(blocks) { b in
                        NavigationLink { destination(b.id) } label: { tile(b, h) }
                            .buttonStyle(PressScale())
                            .opacity(dragging == b.id ? 0.35 : 1)
                            .contentShape(.dragPreview, RoundedRectangle(cornerRadius: 26, style: .continuous))
                            .onDrag {
                                dragging = b.id
                                return NSItemProvider(object: b.id as NSString)
                            }
                            .onDrop(of: [UTType.text], delegate: Reorder(target: b.id, order: $order, dragging: $dragging, save: save))
                    }
                    footer
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            .onDrop(of: [UTType.text], delegate: DropEnd(dragging: $dragging, save: save))
        }
        .background(background.ignoresSafeArea())
        .navigationTitle("Главная")
        .toolbar(.hidden, for: .navigationBar)
        .sensoryFeedback(.selection, trigger: order)
        .onAppear {
            order = Self.parse(orderRaw)
            dragging = nil
        }
    }

    private func save() { orderRaw = order.joined(separator: ",") }

    /// Фон — лёгкое свечение цвета приложения сверху
    private var background: some View {
        ZStack {
            Color(.systemGroupedBackground)
            RadialGradient(colors: [Color.accentColor.opacity(scheme == .dark ? 0.28 : 0.16), .clear],
                           center: .topLeading, startRadius: 0, endRadius: 420)
        }
    }

    // MARK: приветствие

    private var greeting: LocalizedStringKey {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<12: "Доброе утро"
        case 12..<17: "Добрый день"
        case 17..<23: "Добрый вечер"
        default: "Доброй ночи"
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Date.now, format: .dateTime.weekday(.wide).day().month(.wide))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Text(greeting)
                .font(.system(size: 34, weight: .bold, design: .rounded))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 8)
        .padding(.horizontal, 4)
    }

    // MARK: чтение

    /// Чтение — с того места, где остановились: перевод и место
    private func reading(_ h: CGFloat) -> some View {
        let p = panes.panes.first
        let name = p.flatMap { st in store.installed.first { $0.id == st.moduleId }?.name } ?? ""
        let place = p.map { "\(Books.info($0.book)?.name ?? $0.book) \($0.chapter)" } ?? ""
        let accent = Color.accentColor
        return Button {
            if let p { openVerse(p.book, p.chapter, p.verse) }
        } label: {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [accent.mix(with: .white, by: 0.18), accent, accent.mix(with: .black, by: 0.32)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [.white.opacity(0.32), .clear], center: .topLeading, startRadius: 0, endRadius: h * 2.2)
                Image(systemName: "book.pages.fill")
                    .font(.system(size: h * 1.05))
                    .foregroundStyle(.white.opacity(0.13))
                    .rotationEffect(.degrees(-10))
                    .offset(x: 26, y: h * 0.22)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("Продолжить чтение", systemImage: "bookmark.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.88))
                        Text(verbatim: place)
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1).minimumScaleFactor(0.6)
                        if !name.isEmpty {
                            Text(verbatim: name).font(.footnote.weight(.medium)).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(accent.mix(with: .black, by: 0.2))
                        .frame(width: 52, height: 52)
                        .background(.white, in: Circle())
                        .shadow(color: .black.opacity(0.18), radius: 6, y: 3)
                }
                .padding(20)
            }
            .frame(height: h * 1.4)
            .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).strokeBorder(.white.opacity(0.22), lineWidth: 1))
            .shadow(color: accent.opacity(0.35), radius: 16, y: 8)
        }
        .buttonStyle(PressScale())
    }

    // MARK: блок раздела

    private func tile(_ b: Block, _ h: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            LinearGradient(colors: b.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [.white.opacity(0.28), .clear], center: .topLeading, startRadius: 0, endRadius: h * 2)
            Image(systemName: b.symbol)
                .font(.system(size: h * 0.9))
                .foregroundStyle(.white.opacity(0.14))
                .rotationEffect(.degrees(-12))
                .offset(x: 20, y: h * 0.16)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            HStack(spacing: 14) {
                Image(systemName: b.symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 50, height: 50)
                    .glassEffect(.regular.tint(.white.opacity(0.12)), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(b.title)
                        .font(.system(size: 21, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Text(b.subtitle)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white.opacity(0.82))
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white.opacity(0.75))
            }
            .padding(.horizontal, 18)
        }
        .frame(height: h)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.2), lineWidth: 1))
        .shadow(color: b.colors[1].opacity(scheme == .dark ? 0.2 : 0.3), radius: 10, y: 5)
    }

    // MARK: подсказка внизу

    private var footer: some View {
        VStack(spacing: 8) {
            Label("Удерживайте блок, чтобы переставить", systemImage: "hand.draw")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if order != Self.defaultOrder {
                Button("Вернуть порядок по умолчанию") {
                    withAnimation(.snappy) { order = Self.defaultOrder }
                    save()
                }
                .font(.footnote.weight(.semibold))
            }
        }
        .padding(.top, 8)
    }

    @ViewBuilder private func destination(_ id: String) -> some View {
        switch id {
        case "plans": PlansView(embedded: true)
        case "guide": GuideView()
        case "symphony": SymphonyView()
        case "dictionary": DictionaryView()
        case "manuscripts": ManuscriptsBrowser()
        case "maps": MapsView()
        case "sermons": SermonsView()
        case "saved": BookmarksView(embedded: true)
        default: AudioSettingsView()
        }
    }
}

/// Перетаскивание: блок, над которым палец, уступает место перетаскиваемому
private struct Reorder: DropDelegate {
    let target: String
    @Binding var order: [String]
    @Binding var dragging: String?
    let save: () -> Void

    func dropEntered(info: DropInfo) {
        guard let d = dragging, d != target,
              let from = order.firstIndex(of: d), let to = order.firstIndex(of: target) else { return }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
            order.move(fromOffsets: IndexSet(integer: from), toOffset: to > from ? to + 1 : to)
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        save()
        return true
    }
}

/// Отпустили между блоками — тоже конец перетаскивания
private struct DropEnd: DropDelegate {
    @Binding var dragging: String?
    let save: () -> Void

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        save()
        return true
    }
}

/// Нажатие на блок — лёгкое уменьшение
private struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

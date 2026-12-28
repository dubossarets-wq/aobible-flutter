import SwiftUI

/// «Главная» — первый пункт нижнего меню: крупные блоки для быстрого перехода (на экране — около пяти).
/// Сверху — чтение с того места, где остановились, дальше планы, Путеводитель, Симфония и остальные разделы
struct HomeView: View {
    @EnvironmentObject private var panes: PanesStore
    @EnvironmentObject private var store: ModuleStore
    @Environment(\.openVerse) private var openVerse

    private struct Block: Identifiable {
        let id: String
        let title: LocalizedStringKey
        let symbol: String
        let colors: [Color]
    }

    private let blocks: [Block] = [
        Block(id: "plans", title: "Планы", symbol: "calendar", colors: [Color(red: 0.20, green: 0.62, blue: 0.42), Color(red: 0.10, green: 0.45, blue: 0.33)]),
        Block(id: "guide", title: "Путеводитель", symbol: "signpost.right.fill", colors: [Color(red: 0.96, green: 0.58, blue: 0.20), Color(red: 0.85, green: 0.38, blue: 0.12)]),
        Block(id: "symphony", title: "Симфония", symbol: "text.magnifyingglass", colors: [Color(red: 0.40, green: 0.38, blue: 0.90), Color(red: 0.26, green: 0.22, blue: 0.70)]),
        Block(id: "dictionary", title: "Словарь", symbol: "character.book.closed.fill", colors: [Color(red: 0.15, green: 0.62, blue: 0.60), Color(red: 0.08, green: 0.44, blue: 0.46)]),
        Block(id: "manuscripts", title: "Рукописи", symbol: "scroll.fill", colors: [Color(red: 0.66, green: 0.48, blue: 0.32), Color(red: 0.48, green: 0.33, blue: 0.20)]),
        Block(id: "maps", title: "Карты", symbol: "map.fill", colors: [Color(red: 0.25, green: 0.55, blue: 0.85), Color(red: 0.14, green: 0.38, blue: 0.68)]),
        Block(id: "sermons", title: "Проповеди", symbol: "doc.text.fill", colors: [Color(red: 0.86, green: 0.30, blue: 0.42), Color(red: 0.66, green: 0.18, blue: 0.32)]),
        Block(id: "saved", title: "Закладки", symbol: "heart.fill", colors: [Color(red: 0.92, green: 0.36, blue: 0.36), Color(red: 0.72, green: 0.22, blue: 0.26)]),
        Block(id: "audio", title: "Аудио", symbol: "waveform", colors: [Color(red: 0.95, green: 0.24, blue: 0.40), Color(red: 0.62, green: 0.16, blue: 0.48)]),
    ]

    var body: some View {
        GeometryReader { geo in
            // высота блока: на экране помещается около пяти (вместе с отступами)
            let h = max(96, min(150, (geo.size.height - 16) / 5 - 12))
            ScrollView {
                VStack(spacing: 12) {
                    reading(h)
                    ForEach(blocks) { b in
                        NavigationLink { destination(b.id) } label: { tile(b, h) }
                            .buttonStyle(PressScale())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
        }
        .navigationTitle("Главная")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Чтение — с того места, где остановились: перевод и место
    private func reading(_ h: CGFloat) -> some View {
        let p = panes.panes.first
        let name = p.flatMap { st in store.installed.first { $0.id == st.moduleId }?.name } ?? ""
        let place = p.map { "\(Books.info($0.book)?.name ?? $0.book) \($0.chapter)" } ?? ""
        return Button {
            if let p { openVerse(p.book, p.chapter, p.verse) }
        } label: {
            ZStack(alignment: .bottomLeading) {
                LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.72)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "book.fill")
                    .font(.system(size: h * 0.9, weight: .regular))
                    .foregroundStyle(.white.opacity(0.14))
                    .offset(x: 18, y: h * 0.18)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Продолжить чтение").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
                    Text(verbatim: place).font(.system(size: 28, weight: .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                    if !name.isEmpty { Text(verbatim: name).font(.footnote).foregroundStyle(.white.opacity(0.8)).lineLimit(1) }
                }
                .padding(18)
            }
            .frame(height: h * 1.25)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .shadow(color: Color.accentColor.opacity(0.28), radius: 12, y: 6)
        }
        .buttonStyle(PressScale())
    }

    private func tile(_ b: Block, _ h: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            LinearGradient(colors: b.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: b.symbol)
                .font(.system(size: h * 0.82))
                .foregroundStyle(.white.opacity(0.16))
                .offset(x: 14, y: h * 0.12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            HStack(spacing: 14) {
                Image(systemName: b.symbol)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(.white.opacity(0.2), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text(b.title).font(.title3.weight(.bold)).foregroundStyle(.white)
                Spacer()
                Image(systemName: "chevron.right").font(.body.weight(.semibold)).foregroundStyle(.white.opacity(0.7))
            }
            .padding(.horizontal, 18)
        }
        .frame(height: h)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: b.colors[1].opacity(0.25), radius: 10, y: 5)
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

/// Нажатие на блок — лёгкое уменьшение
private struct PressScale: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

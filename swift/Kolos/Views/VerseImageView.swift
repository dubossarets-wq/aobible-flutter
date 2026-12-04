import PhotosUI
import SwiftUI

struct ImageRequest: Identifiable {
    let id = UUID()
    let text: String
    let ref: String
}

private struct ArtGradient: Identifiable {
    let id: String
    let title: String
    let colors: [Color]
    let paper: Bool
}

private let artGradients: [ArtGradient] = [
    ArtGradient(id: "g-stone", title: "Камень", colors: [Color(hex: 0x2B2A28), Color(hex: 0x4A4741), Color(hex: 0x6D675C)], paper: false),
    ArtGradient(id: "g-night", title: "Ночь", colors: [Color(hex: 0x0B1026), Color(hex: 0x1B2A5C), Color(hex: 0x3A5BA9)], paper: false),
    ArtGradient(id: "g-dawn", title: "Рассвет", colors: [Color(hex: 0xC2410C), Color(hex: 0xF07A4D), Color(hex: 0xF2A65A)], paper: false),
    ArtGradient(id: "g-ocean", title: "Океан", colors: [Color(hex: 0x0F4C5C), Color(hex: 0x1E7F8E), Color(hex: 0x4FB3BF)], paper: false),
    ArtGradient(id: "g-forest", title: "Лес", colors: [Color(hex: 0x14352A), Color(hex: 0x2F6B4F), Color(hex: 0x6FA37E)], paper: false),
    ArtGradient(id: "g-wine", title: "Вино", colors: [Color(hex: 0x3B0F2B), Color(hex: 0x7A2048), Color(hex: 0xC25B6B)], paper: false),
    ArtGradient(id: "g-lavender", title: "Лаванда", colors: [Color(hex: 0x3A2E6E), Color(hex: 0x6A5BC2), Color(hex: 0xA99BF0)], paper: false),
    ArtGradient(id: "g-paper", title: "Бумага", colors: [Color(hex: 0xF3E9D7), Color(hex: 0xFAF3E6)], paper: true),
]

/// Фон-градиент: диагональная заливка и мягкий блик в верхнем углу — глубина, как у обоев iOS
private struct GradientFill: View {
    let g: ArtGradient
    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: g.colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                RadialGradient(colors: [Color.white.opacity(g.paper ? 0.5 : 0.16), .clear], center: .topLeading, startRadius: 0, endRadius: max(geo.size.width, geo.size.height) * 0.9)
            }
        }
    }
}

/// Плитка выбора фона: одинаковые скруглённые плитки; выбранная чуть уменьшается и обводится кольцом цвета акцента
/// с зазором (как выбор фото в «Фото» и цвета в системных настройках)
private struct SwatchStyle: ViewModifier {
    let selected: Bool
    func body(content: Content) -> some View {
        content
            .frame(width: 56, height: 56)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
            .scaleEffect(selected ? 0.88 : 1)
            .padding(4)
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2.5)
                    .opacity(selected ? 1 : 0)
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.72), value: selected)
    }
}

extension View {
    fileprivate func swatch(selected: Bool) -> some View { modifier(SwatchStyle(selected: selected)) }
}

private enum ArtFormat: String, CaseIterable, Identifiable {
    case square, portrait, story
    var id: String { rawValue }

    var ratio: CGFloat {
        switch self {
        case .square: return 1
        case .portrait: return 1.25
        case .story: return 16.0 / 9.0
        }
    }

    var title: String {
        switch self {
        case .square: return "Квадрат"
        case .portrait: return "4:5"
        case .story: return "9:16"
        }
    }
}

/// Само изображение: фон (фото или градиент), текст стиха по центру (двигается и меняет размер), ссылка под ним
private struct ArtView: View {
    let text: String
    let ref: String
    let photo: UIImage?
    let gradient: ArtGradient
    let light: Bool
    let size: CGSize
    let scale: CGFloat
    let offset: CGSize

    private var baseFont: CGFloat {
        let len = max(40, Double(text.count))
        return size.width * CGFloat(min(0.085, max(0.04, 0.9 / len.squareRoot())))
    }

    var body: some View {
        ZStack {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill().frame(width: size.width, height: size.height).clipped()
                Color.black.opacity(0.28)
            } else {
                GradientFill(g: gradient)
            }
            VStack(spacing: baseFont * 0.7) {
                Text("«\(text)»")
                    .font(.custom("PT Serif", size: baseFont * scale))
                    .multilineTextAlignment(.center)
                    .lineSpacing(baseFont * scale * 0.2)
                    .shadow(color: photo != nil ? .black.opacity(0.35) : .clear, radius: 8)
                Text(ref)
                    .font(.custom("PT Sans", size: baseFont * scale * 0.62).weight(.bold))
            }
            .foregroundStyle(light ? Color.white : Color(hex: 0x2A1A12))
            .padding(size.width * 0.09)
            .frame(width: size.width, height: size.height)
            .offset(offset)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }
}

/// «Картинка со стихом»: фон (фото с сайта, своё фото или градиент), формат, размер текста; «Поделиться»
struct VerseImageSheet: View {
    @Environment(\.dismiss) private var dismiss
    let text: String
    let ref: String

    @State private var photos: [[String: Any]] = []
    @State private var bg = "g-stone"
    @State private var photo: UIImage?
    @State private var format: ArtFormat = .square
    @State private var scale = 1.0
    @State private var offset = CGSize.zero
    @State private var dragBase = CGSize.zero
    @State private var pinchBase: Double?
    /// Привязка к центру (как во Flutter): ближе 2,5 % к середине — текст прилипает, видны направляющие
    @State private var dragging = false
    @State private var snapX = false
    @State private var snapY = false
    private static let snap: CGFloat = 0.025
    @State private var rendered: UIImage?
    @State private var item: PhotosPickerItem?

    private var gradient: ArtGradient {
        artGradients.first { $0.id == bg } ?? artGradients[0]
    }

    private var tone: String {
        (photos.first { ($0["id"] as? String) == bg }?["tone"] as? String) ?? "dark"
    }

    private var light: Bool {
        photo != nil ? tone != "light" : !gradient.paper
    }

    private let previewWidth: CGFloat = 330

    private var size: CGSize {
        CGSize(width: previewWidth, height: previewWidth * format.ratio)
    }

    private var key: String {
        "\(bg)|\(format.rawValue)|\(scale)|\(offset.width)|\(offset.height)|\(photo != nil)"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ArtView(text: text, ref: ref, photo: photo, gradient: gradient, light: light, size: size, scale: scale, offset: offset)
                        .overlay { guides }
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        // касания — только по самой картинке: текст, сдвинутый за край, не ловит свайпы рядом с ней
                        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .gesture(
                            DragGesture()
                                .onChanged { drag($0.translation) }
                                .onEnded { _ in
                                    dragBase = offset
                                    withAnimation(.easeOut(duration: 0.14)) { dragging = false }
                                }
                        )
                        .simultaneousGesture(
                            MagnifyGesture()
                                .onChanged {
                                    if pinchBase == nil { pinchBase = scale }
                                    scale = min(2.5, max(0.5, (pinchBase ?? scale) * $0.magnification))
                                }
                                .onEnded { _ in pinchBase = nil }
                        )
                    Text("Двигайте текст пальцем, размер — двумя пальцами.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    CapsuleSwitcher(options: ArtFormat.allCases.map { (value: $0, title: String(localized: String.LocalizationValue($0.title))) }, selection: $format)
                    HStack {
                        Text("Размер текста")
                        EdgeSlider(value: $scale, range: 0.5...2.5)
                        Button {
                            withAnimation(.easeOut(duration: 0.2)) { scale = 1; offset = .zero }
                            dragBase = .zero
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                        }
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.circle)
                        .accessibilityLabel("Сбросить")
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 4) {
                            PhotosPicker(selection: $item, matching: .images) {
                                VStack(spacing: 3) {
                                    Image(systemName: "photo.badge.plus").font(.title3)
                                    Text("Своё фото").font(.system(size: 10, weight: .medium))
                                }
                                .foregroundStyle(Color.accentColor)
                                .frame(width: 56, height: 56)
                                .background(.fill.tertiary)
                                .swatch(selected: bg == "own")
                            }
                            ForEach(artGradients) { g in
                                Button { pick(g.id) } label: {
                                    GradientFill(g: g).swatch(selected: bg == g.id)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text(LocalizedStringKey(g.title)))
                            }
                            ForEach(Array(photos.enumerated()), id: \.offset) { _, p in
                                if let id = p["id"] as? String, let thumb = p["thumb"] as? String {
                                    Button { pick(id) } label: {
                                        AsyncImage(url: URL(string: Net.bases[0] + "images/verse-bg/" + thumb)) { img in
                                            img.resizable().scaledToFill()
                                        } placeholder: {
                                            Color.gray.opacity(0.25)
                                        }
                                        .swatch(selected: bg == id)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .bleedingRow()
                    if let p = photos.first(where: { ($0["id"] as? String) == bg }) {
                        Text("Фото: \(p["title"] as? String ?? "")" + (p["author"].map { " — \($0)" } ?? "") + " (\(p["license"] as? String ?? ""))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
                .padding(16)
            }
            .navigationTitle("Картинка со стихом")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // слева — отправить, справа — крестик
                ToolbarItem(placement: .topBarLeading) {
                    if let img = rendered {
                        ShareLink(item: Image(uiImage: img), preview: SharePreview(ref, image: Image(uiImage: img))) {
                            Label("Поделиться", systemImage: "square.and.arrow.up")
                        }
                    } else {
                        ProgressView()
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: { Image(systemName: "xmark") }
                        .accessibilityLabel("Закрыть")
                }
            }
            .task {
                if let j = await Net.json("images/verse-bg/index.json"), let list = j["images"] as? [[String: Any]] {
                    photos = list
                    if let first = list.first?["id"] as? String { pick(first) }
                }
            }
            .task(id: key) {
                try? await Task.sleep(nanoseconds: 350_000_000)
                if Task.isCancelled { return }
                render()
            }
            .onChange(of: item) { _, new in
                guard let new else { return }
                Task {
                    if let d = try? await new.loadTransferable(type: Data.self), let img = UIImage(data: d) {
                        bg = "own"
                        photo = img
                    }
                }
            }
        }
    }

    /// Ведут текст: смещение не дальше 45 % от центра; у середины — прилипает с «щелчком»
    private func drag(_ t: CGSize) {
        if !dragging { withAnimation(.easeOut(duration: 0.14)) { dragging = true } }
        let fx = min(0.45, max(-0.45, (dragBase.width + t.width) / size.width))
        let fy = min(0.45, max(-0.45, (dragBase.height + t.height) / size.height))
        let sx = abs(fx) < Self.snap, sy = abs(fy) < Self.snap
        if (sx && !snapX) || (sy && !snapY) { UISelectionFeedbackGenerator().selectionChanged() }
        withAnimation(.easeOut(duration: 0.14)) {
            snapX = sx
            snapY = sy
        }
        offset = CGSize(width: sx ? 0 : fx * size.width, height: sy ? 0 : fy * size.height)
    }

    /// Направляющие по центру — пока текст ведут и он прилип к середине (в готовую картинку не попадают)
    private var guides: some View {
        ZStack {
            Rectangle().fill(Color.white.opacity(0.7)).frame(width: 1).opacity(dragging && snapX ? 1 : 0)
            Rectangle().fill(Color.white.opacity(0.7)).frame(height: 1).opacity(dragging && snapY ? 1 : 0)
        }
        .allowsHitTesting(false)
    }

    private func pick(_ id: String) {
        bg = id
        guard let p = photos.first(where: { ($0["id"] as? String) == id }), let file = p["file"] as? String else {
            photo = nil
            return
        }
        photo = nil
        Task {
            if let d = try? await Net.fetch("images/verse-bg/" + file), let img = UIImage(data: d), bg == id {
                photo = img
            }
        }
    }

    /// Готовим файл 1080 пикселей в ширину — то, что уходит в «Поделиться»
    private func render() {
        let r = ImageRenderer(content: ArtView(text: text, ref: ref, photo: photo, gradient: gradient, light: light, size: size, scale: scale, offset: offset))
        r.scale = 1080 / previewWidth
        rendered = r.uiImage
    }
}

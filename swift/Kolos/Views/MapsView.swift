import MapKit
import SwiftUI

/// Карты: места на карте (поиск по названию) и карты-картинки (с увеличением)
struct MapsView: View {
    @EnvironmentObject private var store: ModuleStore
    @State private var kind = 0
    @State private var query = ""
    @State private var found: [BiblePlace] = []
    /// Ничего не нашлось — близкие по написанию названия («Возможно, вы искали»)
    @State private var suggestions: [BiblePlace] = []

    var body: some View {
        List {
            Section {
                CapsuleSwitcher(options: [(0, String(localized: "Места")), (1, String(localized: "Карты"))], selection: $kind)
                // переключатель лежит прямо на сером фоне, без белого блока вокруг
                .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }
            if kind == 0 {
                if store.placeModules.isEmpty {
                    Section {
                        Text("Установите модуль «Места»: «Ещё» → «Библиотека модулей».").foregroundStyle(.secondary)
                    }
                } else if query.trimmingCharacters(in: .whitespaces).count < 2 {
                    Section {
                        Text("Введите название места, например «Иерусалим» или «Вифлеем».").foregroundStyle(.secondary)
                    }
                }
                ForEach(found) { p in
                    NavigationLink {
                        PlaceDetail(place: p)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name)
                            if !p.modern.isEmpty { Text(p.modern).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
                // не нашлось — предлагаем похожие названия; нажатие открывает место
                if found.isEmpty, query.trimmingCharacters(in: .whitespaces).count >= 2, !store.placeModules.isEmpty {
                    if suggestions.isEmpty {
                        Section {
                            Text("Мест с таким названием нет.").foregroundStyle(.secondary)
                        }
                    } else {
                        Section("Возможно, вы искали") {
                            ForEach(suggestions) { p in
                                NavigationLink {
                                    PlaceDetail(place: p)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(p.name)
                                        if !p.modern.isEmpty { Text(p.modern).font(.caption).foregroundStyle(.secondary) }
                                    }
                                }
                            }
                        }
                    }
                }
            } else {
                let maps = store.mapImages()
                if maps.isEmpty {
                    Section {
                        Text("Установите модуль «Карты»: «Ещё» → «Библиотека модулей».").foregroundStyle(.secondary)
                    }
                }
                ForEach(maps) { m in
                    NavigationLink {
                        MapImageView(map: m)
                    } label: {
                        Text(m.title)
                    }
                }
            }
        }
        .navigationTitle("Карты")
        .navigationBarTitleDisplayMode(.inline)
        .bottomSearch($query, prompt: "Название места")
        .onChange(of: query) { _, q in
            found = store.searchPlaces(q)
            suggestions = found.isEmpty ? store.suggestPlaces(q) : []
        }
    }
}

/// Место: карта Apple с отметкой, описание и стихи, где оно упомянуто
struct PlaceDetail: View {
    @Environment(\.openVerse) private var openVerse
    @Environment(\.dismiss) private var dismiss
    let place: BiblePlace
    /// «Обычная карта / Спутник»
    @State private var satellite = false
    /// Книга, места которой показаны в «Где упомянуто» (нет выбора — первая)
    @State private var bookFilter: String?
    /// Карта раскрыта вниз — на всю высоту окна
    @State private var mapOpen = false

    /// Масштаб по виду места: область — крупно, хребет, долина, река, водоём, пустыня — средне, остальное — город с окрестностями
    private var span: Double {
        let t = place.type.lowercased()
        if ["област", "страна", "регион", "царств", "земля", "провинц", "полуостров", "остров"].contains(where: { t.contains($0) }) { return 6 }
        if ["хребет", "долин", "рек", "озер", "озёр", "мор", "залив", "пустын", "ручей", "поток"].contains(where: { t.contains($0) }) { return 2.5 }
        return 0.4
    }

    private func ref(_ osis: String) -> (String, Int, Int)? {
        guard let r = OsisRef(osis) else { return nil }
        return (r.book, r.chapter, r.verse)
    }

    /// Упоминания по книгам (в порядке книг Библии): глава и стих
    private var groups: [(book: String, items: [(chapter: Int, verse: Int)])] {
        var by: [String: [(chapter: Int, verse: Int)]] = [:]
        for r in place.refs {
            guard let x = ref(r) else { continue }
            by[x.0, default: []].append((x.1, x.2))
        }
        let order = Dictionary(uniqueKeysWithValues: Books.all.enumerated().map { ($1.id, $0) })
        return by.keys.sorted { (order[$0] ?? 999) < (order[$1] ?? 999) }.map { ($0, by[$0] ?? []) }
    }

    var body: some View {
        let coord = CLLocationCoordinate2D(latitude: place.lat, longitude: place.lng)
        List {
            Section {
                Map(initialPosition: .region(MKCoordinateRegion(center: coord, span: MKCoordinateSpan(latitudeDelta: span, longitudeDelta: span)))) {
                    Marker(place.name, coordinate: coord)
                }
                .mapStyle(satellite ? .hybrid : .standard)
                // раскрытая — до нижнего края окна (над меню), свёрнутая — 280
                .containerRelativeFrame(.vertical) { h, _ in mapOpen ? max(280, h - 150) : 280 }
                .overlay(alignment: .topTrailing) {
                    Button {
                        withAnimation(.snappy(duration: 0.35)) { mapOpen.toggle() }
                    } label: {
                        Image(systemName: mapOpen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 40, height: 40)
                            .glassEffect(.regular.interactive(), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(10)
                    .accessibilityLabel(mapOpen ? "Свернуть карту" : "Раскрыть карту")
                }
                .listRowInsets(EdgeInsets())
                CapsuleSwitcher(options: [(false, String(localized: "Обычная карта")), (true, String(localized: "Спутник"))], selection: $satellite)
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                Link("Спутник Google", destination: URL(string: "https://www.google.com/maps/@\(place.lat),\(place.lng),2000m/data=!3m1!1e3")!)
            }
            Section {
                if !place.type.isEmpty { LabeledContent("Что это", value: place.type) }
                if !place.modern.isEmpty { LabeledContent("Сейчас", value: place.modern) }
                if let c = place.confidence { LabeledContent("Уверенность отождествления", value: "\(c)%") }
                if !place.descr.isEmpty { Text(place.descr) }
            }
            if !place.refs.isEmpty {
                // не весь список подряд: сначала книги, где упомянуто, под ними — места выбранной книги плашками
                let gs = groups
                let sel = gs.first { $0.book == bookFilter } ?? gs.first
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(gs, id: \.book) { g in
                                RefChip(label: (Books.info(g.book)?.short ?? g.book).replacingOccurrences(of: ".", with: ""),
                                        count: g.items.count, on: g.book == sel?.book) {
                                    bookFilter = g.book
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    .softEdges()
                    .listRowInsets(EdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    if let sel {
                        FlowRow {
                            ForEach(Array(sel.items.enumerated()), id: \.offset) { _, it in
                                RefChip(label: "\(it.chapter):\(it.verse)") {
                                    dismiss()
                                    openVerse(sel.book, it.chapter, it.verse)
                                }
                            }
                        }
                        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 8, trailing: 16))
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                    }
                } header: {
                    Text("Где упомянуто")
                } footer: {
                    Text("Выберите книгу — ниже её места. Нажатие открывает стих.")
                }
            }
            Section {
                Text("\(place.moduleName), \(place.license.isEmpty ? "OpenBible.info, CC BY 4.0" : place.license)").font(.caption).foregroundStyle(.secondary)
            }
        }
        .navigationTitle(place.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // место уходит текстом: название, координаты и ссылки на карты Apple и Google
            ToolbarItem(placement: .topBarTrailing) {
                ShareLink(item: place.shareText, subject: Text(place.name)) {
                    Image(systemName: "square.and.arrow.up")
                }
                .accessibilityLabel("Поделиться")
            }
        }
    }
}

/// Карта-картинка с увеличением двумя пальцами
struct MapImageView: View {
    let map: MapImage

    var body: some View {
        // настоящая прокрутка с масштабом UIKit: щипок, двойное касание, сдвиг пальцем в увеличенном виде
        ZoomScrollImage(url: map.url)
            .ignoresSafeArea(edges: .horizontal)
            .safeAreaInset(edge: .bottom) {
                Text(map.descr)
                    .font(.footnote)
                    .lineLimit(5)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.ultraThinMaterial)
            }
            .navigationTitle(map.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareImageButton(url: map.url, caption: [map.title, map.descr].filter { !$0.isEmpty }.joined(separator: "\n"))
                }
            }
    }
}

/// Картинка с настоящим масштабом (UIScrollView): щипок до 8× — от точки между пальцами, двойное касание — 3× в этой
/// точке и обратно. Картинка ровно по своим пропорциям и по центру, за её край не утащить. marks — места стиха на снимке
/// рукописи ([x, y, ширина, высота] в долях снимка): еле заметным жёлтым, увеличиваются вместе со снимком
struct ZoomScrollImage: UIViewRepresentable {
    let url: URL?
    var marks: [[Double]]? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> FitScroll {
        let sv = FitScroll()
        let c = context.coordinator
        sv.delegate = c
        sv.minimumZoomScale = 1
        sv.maximumZoomScale = 8
        sv.bouncesZoom = true
        sv.showsHorizontalScrollIndicator = false
        sv.showsVerticalScrollIndicator = false
        sv.contentInsetAdjustmentBehavior = .never
        sv.decelerationRate = .fast
        sv.backgroundColor = .clear
        let iv = UIImageView()
        iv.contentMode = .scaleAspectFit
        sv.addSubview(iv)
        sv.imageView = iv
        c.imageView = iv
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.hidesWhenStopped = true
        sv.addSubview(spinner)
        sv.spinner = spinner
        let double = UITapGestureRecognizer(target: c, action: #selector(Coordinator.doubleTap(_:)))
        double.numberOfTapsRequired = 2
        sv.addGestureRecognizer(double)
        c.scroll = sv
        sv.marks = marks
        c.load(url, into: sv)
        return sv
    }

    func updateUIView(_ sv: FitScroll, context: Context) {
        sv.marks = marks
        context.coordinator.load(url, into: sv)
    }

    /// Прокрутка, которая держит картинку по размеру окна (пока не увеличена) и по центру
    final class FitScroll: UIScrollView {
        var imageView: UIImageView?
        var spinner: UIActivityIndicatorView?
        var marks: [[Double]]? {
            didSet { if oldValue != marks { rebuildMarks() } }
        }
        private var markViews: [UIView] = []
        /// Под какой размер окна картинка уложена; другой — уложить заново
        private var fitted: CGSize = .zero

        override func layoutSubviews() {
            super.layoutSubviews()
            spinner?.center = CGPoint(x: contentOffset.x + bounds.width / 2, y: contentOffset.y + bounds.height / 2)
            if zoomScale <= 1.001, fitted != bounds.size { fit() }
        }

        /// Снимок загрузился — уложить его заново
        func refit() {
            setZoomScale(1, animated: false)
            fitted = .zero
            setNeedsLayout()
        }

        private func fit() {
            guard let iv = imageView, bounds.width > 0, bounds.height > 0 else { return }
            fitted = bounds.size
            var size = bounds.size
            if let s = iv.image?.size, s.width > 0, s.height > 0 {
                let k = min(bounds.width / s.width, bounds.height / s.height)
                size = CGSize(width: (s.width * k).rounded(), height: (s.height * k).rounded())
            }
            iv.transform = .identity
            iv.frame = CGRect(origin: .zero, size: size)
            contentSize = size
            layoutMarks()
            center()
            contentOffset = CGPoint(x: -contentInset.left, y: -contentInset.top)
        }

        /// Картинка меньше окна — по центру (поля вместо пустой области, в которую можно было уехать)
        func center() {
            guard let iv = imageView else { return }
            let x = max(0, (bounds.width - iv.frame.width) / 2)
            let y = max(0, (bounds.height - iv.frame.height) / 2)
            contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
        }

        private func rebuildMarks() {
            markViews.forEach { $0.removeFromSuperview() }
            markViews = (marks ?? []).filter { $0.count == 4 }.map { _ in
                let v = UIView()
                v.backgroundColor = UIColor(red: 1, green: 0.84, blue: 0, alpha: 0.3)
                v.layer.cornerRadius = 4
                v.layer.compositingFilter = "multiplyBlendMode"
                v.isUserInteractionEnabled = false
                imageView?.addSubview(v)
                return v
            }
            layoutMarks()
        }

        /// Пометки — в координатах картинки без масштаба: увеличиваются вместе с ней
        private func layoutMarks() {
            guard let b = imageView?.bounds.size else { return }
            for (v, r) in zip(markViews, (marks ?? []).filter { $0.count == 4 }) {
                v.frame = CGRect(x: r[0] * b.width, y: r[1] * b.height, width: r[2] * b.width, height: r[3] * b.height)
            }
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var imageView: UIImageView?
        weak var scroll: FitScroll?
        private var loaded: URL?

        func load(_ url: URL?, into sv: FitScroll) {
            guard let url, url != loaded else { return }
            loaded = url
            sv.spinner?.startAnimating()
            Task { @MainActor [weak self, weak sv] in
                let data = try? await URLSession.shared.data(from: url).0
                guard let self, let sv, self.loaded == url else { return }
                sv.spinner?.stopAnimating()
                if let data, let img = UIImage(data: data) {
                    self.imageView?.image = img
                    sv.refit()
                }
            }
        }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            (scrollView as? FitScroll)?.center()
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let sv = scroll, let iv = imageView else { return }
            if sv.zoomScale > 1.01 {
                sv.setZoomScale(1, animated: true)
            } else {
                let p = g.location(in: iv)
                let z: CGFloat = 3
                let size = CGSize(width: sv.bounds.width / z, height: sv.bounds.height / z)
                sv.zoom(to: CGRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height), animated: true)
            }
        }
    }
}

/// Подстрочник стиха: слова перевода, под каждым — слово оригинала, его чтение и номер Стронга. Три источника: Винокуров
/// (главный; Новый Завет), подстрочник на основе синодального перевода и Вульгата (значения по словарю).
/// Над словами закреплены переключатель переводов и стих; кнопки в шапке и смахивание влево-вправо листают стихи
struct InterlinearSheet: View {
    private enum Source: String {
        case vin, syn, lxx, vulg

        var module: String {
            switch self {
            case .vin: return "vin-interlinear"
            case .syn: return "rst-interlinear"
            case .lxx: return "lxx-swete"
            case .vulg: return "vulg-interlinear"
            }
        }

        var title: String {
            switch self {
            case .vin: return String(localized: "Винокуров")
            case .syn: return String(localized: "Синодальный")
            case .lxx: return String(localized: "Септуагинта")
            case .vulg: return String(localized: "Вульгата")
            }
        }
    }

    /// Стих, чьи слова рисует страница: показанный или соседний, выезжающий из-под пальца
    private struct VerseAt: Equatable {
        let c: Int
        let v: Int
    }

    private struct VulgWord {
        let form: String
        let lemma: String
        let gloss: String
    }

    @EnvironmentObject private var store: ModuleStore
    @EnvironmentObject private var marks: MarksStore
    @EnvironmentObject private var sermons: SermonStore
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    let book: String
    /// Перевод, из которого открыли окно: его стих написан над подстрочником
    let moduleId: String
    /// Действия над стихом (как в читалке): заметка, проповедь, подборка, картинка, сообщение
    @State private var noteOpen = false
    @State private var noteText = ""
    @State private var sermonPick: SermonPick?
    @State private var collectItems: [MarkItem]?
    @State private var imageReq: ImageRequest?
    @State private var toast: String?
    /// Подобранные значения слов Септуагинты для показанного стиха (считаются один раз, а не при каждой перерисовке)
    private final class LxxMemo {
        var words: [String: [LxxWord]] = [:]
    }
    @State private var lxxMemo = LxxMemo()
    /// Растёт, когда подстрочник Винокурова доставлен: слова Септуагинты пересчитываются
    @State private var vinReady = 0
    /// Какой стих показан сейчас (стрелками и смахиванием листается)
    @State private var c: Int
    @State private var v: Int
    /// Откуда въезжает следующий стих (при листании назад — с другой стороны)
    @State private var dir: Edge = .trailing
    /// Сколько стихов в каждой главе книги — для листания через границу главы
    @State private var counts: [Int: Int] = [:]
    /// Окно всегда открывается на Винокурове; выбранное в этом окне — пока оно открыто
    @State private var picked: Source?
    /// Сколько раз стих перелистнули пальцем — для отклика
    @State private var pagedCount = 0
    /// Окна слова и статьи — те же, что в тексте Библии (со формой слова «В этом стихе»)
    @StateObject private var req = StudyRequests()
    @Environment(\.openVerse) private var openVerse
    /// Модуль подстрочника ставится при первом открытии вкладки
    @State private var loading = false
    @State private var failed = false

    init(book: String, chapter: Int, verse: Int, moduleId: String) {
        self.book = book
        self.moduleId = moduleId
        _c = State(initialValue: chapter)
        _v = State(initialValue: verse)
    }

    /// Окно открыли из еврейского текста (OSHB)
    private var fromHebrew: Bool {
        moduleId == "oshb" || store.module(moduleId)?.language == "he"
    }

    /// Новый Завет: Винокуров, синодальный, Вульгата. Ветхий Завет — так же: Винокуров (под словами Септуагинты), синодальный
    /// (под еврейскими словами), Вульгата; открыли из еврейского текста — синодальный первым. У неканонических книг еврейского нет
    private var sources: [Source] {
        if Books.info(book)?.t == "NT" { return [.vin, .syn, .vulg] }
        if Books.info(book)?.dc == true { return [.lxx, .vulg] }
        return fromHebrew ? [.syn, .lxx, .vulg] : [.lxx, .syn, .vulg]
    }

    /// Название в меню: в Ветхом Завете под словами Септуагинты — тот же Винокуров, что и в Новом
    private func tabTitle(_ s: Source) -> String {
        if s == .lxx && Align.vinOTBooks.contains(book) { return Source.vin.title }
        return s.title
    }

    private var source: Source {
        if let p = picked, sources.contains(p) { return p }
        return sources[0]
    }

    private var chapterCount: Int {
        store.module(moduleId)?.books.first { $0.id == book }?.chapters ?? c
    }

    private var at: VerseAt { VerseAt(c: c, v: v) }

    /// Соседний стих (d = 1 — следующий, -1 — предыдущий), через границу главы тоже; на краю книги — нет
    private func neighbor(_ d: Int) -> VerseAt? {
        if d < 0 {
            if v > 1 { return VerseAt(c: c, v: v - 1) }
            return c > 1 ? VerseAt(c: c - 1, v: max(1, counts[c - 1] ?? 1)) : nil
        }
        if v < (counts[c] ?? v) { return VerseAt(c: c, v: v + 1) }
        return c < chapterCount ? VerseAt(c: c + 1, v: 1) : nil
    }

    private var canPrev: Bool { neighbor(-1) != nil }
    private var canNext: Bool { neighbor(1) != nil }

    /// Стрелки сверху: слова въезжают с той стороны, куда листаем
    private func step(_ d: Int) {
        guard let n = neighbor(d) else { return }
        dir = d > 0 ? .trailing : .leading
        DispatchQueue.main.async {
            withAnimation(.snappy(duration: 0.3)) {
                c = n.c
                v = n.v
            }
        }
    }

    /// Другой перевод: слова въезжают с той стороны, куда он стоит в переключателе
    private func select(_ new: Source) {
        guard new != source else { return }
        let from = sources.firstIndex(of: source) ?? 0
        let to = sources.firstIndex(of: new) ?? 0
        dir = to > from ? .trailing : .leading
        // направление должно попасть в уходящий вид раньше, чем он начнёт уходить, — меняем перевод следующим проходом
        DispatchQueue.main.async {
            withAnimation(.snappy(duration: 0.3)) { picked = new }
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // сверху закреплён переключатель переводов; стих и слова под ним — одна страница, листается целиком
                switcher
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 10)
                // страница уезжает целиком, на её место въезжает другая (в сторону смахивания); если стих тянут пальцем —
                // страница идёт за пальцем, а рядом выезжает соседний стих
                pager
                // слова прокручиваются до самого низа окна (под полосой «домой»), а не обрезаются по краю безопасной
                // зоны; отступ снизу у содержимого — та же полоса, чтобы последние слова можно было докрутить
                .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomInset = $0 }
                .clipped()
                .ignoresSafeArea(.container, edges: .bottom)
            }
            // функции над стихом — плавающей панелью у самого низа экрана: отступ снизу такой же, как по бокам (16). Слой
            // растянут на весь экран, включая полосу «домой», — иначе 16 отсчитывались бы от её верха (получалось около 50)
            .overlay {
                actionBar
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .ignoresSafeArea(.container, edges: .bottom)
            }
            .sensoryFeedback(.selection, trigger: pagedCount)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("\(Books.info(book)?.short ?? book) \(c):\(v)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // две круглые кнопки слева от заголовка — к предыдущему и следующему стиху
                ToolbarItem(placement: .topBarLeading) {
                    Button { step(-1) } label: { Image(systemName: "chevron.left") }
                        .disabled(!canPrev)
                        .accessibilityLabel("Предыдущий стих")
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button { step(1) } label: { Image(systemName: "chevron.right") }
                        .disabled(!canNext)
                        .accessibilityLabel("Следующий стих")
                }
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
            .background(StudySheets(req: req) { bb, cc, vv in
                openVerse(bb, cc, vv)
                dismiss()
            })
            .task(id: source.module) { await ensure(source.module) }
            .task { await ensureVinOT() }
            .task { counts = store.verseCounts(module: moduleId, book: book) }
            // остальные вкладки докачиваются сразу (не при нажатии на них) и значения слов Септуагинты считаются заранее:
            // переключение на другой перевод — без ожидания
            .task { await prefetchTabs() }
            .task(id: "\(c):\(v)") { await prefetchLxx() }
            .sheet(isPresented: $noteOpen) { noteEditor }
            .sheet(item: $sermonPick) { p in SermonPickerSheet(onPick: p.onPick) }
            .sheet(isPresented: Binding(get: { collectItems != nil }, set: { if !$0 { collectItems = nil } })) {
                CollectSheet(items: collectItems ?? []) { flash(String(localized: "Добавлено в подборку «\($0)»")) }
            }
            .sheet(item: $imageReq) { r in VerseImageSheet(text: r.text, ref: r.ref) }
            .overlay(alignment: .top) {
                if let t = toast {
                    Text(t)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .glassEffect(.regular, in: Capsule())
                        .padding(.top, 8)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(.default, value: toast)
        }
        .presentationDetents([.large])
        // Непрозрачный фон — внутри окна, а не presentationBackground: со своим presentationBackground система в iOS 26 не растягивает окно плавно из «парящего» вида на всю ширину (поднимается, а ширина прибавляется рывком)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    /// Название книги на языке открытого перевода (у еврейского текста — еврейское, у греческого — греческое, как над текстом);
    /// у модуля названия нет — по языку перевода
    private func textBookName() -> String {
        guard let m = store.module(moduleId), let b = m.books.first(where: { $0.id == book }) else { return Books.info(book)?.name ?? book }
        return b.native.isEmpty ? BookLocale.fallbackName(book, raw: b.rawName, language: m.language) : b.native
    }

    private func flash(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            if toast == text { toast = nil }
        }
    }

    /// Только значок: компактная панель по центру, подписи — для VoiceOver. Включённое (любимое, закладка, заметка) — цветом акцента
    private func actionButton(_ icon: String, _ title: LocalizedStringKey, on: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 22))
                .foregroundStyle(on ? Color.accentColor : Color.primary)
                .frame(width: 46, height: 50)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    /// Функции над стихом — внизу окна: любимые, закладка, заметка, в проповедь, копировать; остальное — в меню «⋯»
    /// (поделиться, цвет, подборка, картинка со стихом)
    private var actionBar: some View {
        let q = store.verseText(module: moduleId, book: book, chapter: c, verse: v) ?? ""
        let key = MarksStore.key(book, c, v)
        let favorite = marks.isFavorite(key)
        let bookmarked = marks.isBookmarked(book, c, v)
        let short = Books.info(book)?.short ?? book
        let ref = "\(short) \(c):\(v)"
        let quote = "\"\(q)\" - \(ref)"
        return HStack(spacing: 2) {
            actionButton(favorite ? "heart.fill" : "heart", favorite ? "Убрать из любимых" : "В любимые", on: favorite) {
                marks.toggleFavorite(book, c, v, text: q)
            }
            actionButton(bookmarked ? "bookmark.fill" : "bookmark", bookmarked ? "Убрать закладку" : "Закладка", on: bookmarked) {
                marks.toggleBookmark(book, c, v, text: String(q.prefix(160)))
                flash(bookmarked ? String(localized: "Закладка удалена") : String(localized: "Закладка: \(ref)"))
            }
            actionButton("note.text", "Заметка", on: marks.note(key) != nil) {
                noteText = marks.note(key) ?? ""
                noteOpen = true
            }
            actionButton("scroll", "В проповедь") {
                sermonPick = SermonPick { id in
                    sermons.addVerses(to: id, items: [VerseItem(book: book, chapter: c, verse: v, text: q, moduleId: moduleId)], moduleId: moduleId)
                    flash(String(localized: "Добавлено в проповедь"))
                }
            }
            actionButton("doc.on.doc", "Копировать") {
                UIPasteboard.general.string = quote
                flash(String(localized: "Стих скопирован"))
            }
            Menu {
                ShareLink(item: quote, preview: SharePreview(ref)) { Label("Поделиться", systemImage: "square.and.arrow.up") }
                Menu {
                    ForEach(hlColors) { col in
                        Button {
                            marks.setHighlight(keys: [key], color: col.id)
                        } label: {
                            Label(marks.colorName(col), systemImage: "circle.fill")
                        }
                        .tint(col.color)
                    }
                    Button("Убрать выделение цветом", role: .destructive) { marks.setHighlight(keys: [key], color: nil) }
                } label: { Label("Выделить цветом", systemImage: "highlighter") }
                Button {
                    collectItems = [MarkItem(book: book, chapter: c, verse: v, text: q)]
                } label: { Label("В подборку…", systemImage: "folder.badge.plus") }
                Button {
                    imageReq = ImageRequest(text: q, ref: "\(textBookName()) \(c):\(v)")
                } label: { Label("Картинка со стихом", systemImage: "photo") }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 22))
                    .foregroundStyle(.primary)
                    .frame(width: 46, height: 50)
                    .contentShape(Rectangle())
            }
            .tint(.primary)
            .accessibilityLabel("Ещё")
        }
        .padding(.horizontal, 8)
        .glassEffect(.regular, in: Capsule())
        // тень — чтобы стеклянная панель была видна на светлом фоне
        .shadow(color: .black.opacity(0.14), radius: 14, y: 4)
        .disabled(q.isEmpty)
        .opacity(q.isEmpty ? 0.45 : 1)
    }

    private var noteEditor: some View {
        NavigationStack {
            TextEditor(text: $noteText)
                .padding(12)
                .navigationTitle("Заметка")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Отмена") { noteOpen = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Сохранить") {
                            marks.setNote(MarksStore.key(book, c, v), noteText)
                            noteOpen = false
                        }
                    }
                }
        }
        .presentationDetents([.medium])
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    /// Страница со словами одного стиха (прокручивается отдельно)
    private func page(_ s: Source, at: VerseAt) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                content(for: s, at: at)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if !(s == source && (loading || failed)) && store.module(s.module) != nil {
                    Text(hint(for: s, at: at)).font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            .padding(.bottom, Self.barSpace)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var pager: some View {
        VersePager(id: "\(c):\(v)", edge: dir, current: versePage(at),
                   sideKey: { (d: Int) -> String? in
                       guard let n = neighbor(d) else { return nil }
                       return "\(n.c):\(n.v):\(source.rawValue)"
                   },
                   side: { (d: Int) in versePage(neighbor(d) ?? at) },
                   turn: { (d: Int) in turnByFinger(d) })
    }

    /// Страница стиха: карточка со стихом и слова под ней
    private func versePage(_ at: VerseAt) -> some View {
        VStack(spacing: 0) {
            quoteCard(at)
                .padding(.horizontal, 16)
                .padding(.bottom, 10)
            // другой перевод: карточка стоит на месте, въезжают только слова
            ZStack {
                page(source, at: at)
                    .id(source.rawValue)
                    .transition(.push(from: dir))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
        }
    }

    /// Страницу перелистнули пальцем (она уже доехала): показываем тот же стих без анимации
    private func turnByFinger(_ d: Int) {
        guard let n = neighbor(d) else { return }
        c = n.c
        v = n.v
        pagedCount += 1
    }

    private var switcher: some View {
        HStack(spacing: 12) {
            Text("Перевод")
            Spacer(minLength: 0)
            Picker("Перевод", selection: Binding(get: { source }, set: { select($0) })) {
                ForEach(sources, id: \.self) { Text(tabTitle($0)).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
        .padding(.leading, 18)
        .padding(.trailing, 6)
        .frame(minHeight: 52)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    /// Высота полосы «домой» под словами — по ней панель действий встаёт на 16 от нижнего края экрана
    @State private var bottomInset: CGFloat = 0
    /// Сколько прибавлено снизу к прокрутке слов: панель (50) + отступ от края (16) + небольшой зазор — последние слова
    /// поднимаются над панелью и не перекрываются ею
    private static let barSpace: CGFloat = 50 + 16 + 14

    /// Текст стиха; слова, выделенные в подстрочнике, — цветом или жирным
    /// raw — стих с разметкой: у слов RST+ номера Стронга, по ним находится слово, выделенное на любой вкладке
    private func markedQuote(_ raw: String, at: VerseAt) -> Text {
        let marked = marks.wordTextMarks(book, at.c, at.v)
        let smarked = marks.wordStrongMarks(book, at.c, at.v)
        let toks = Markup.parse(raw)
        var a = AttributedString(toks.map(\.text).joined())
        a.font = .system(size: 17, design: .serif)
        guard !marked.isEmpty || !smarked.isEmpty else { return Text(a) }
        let skeys = WordKey.strongKeys(toks.map(\.strongs))
        var occ: [String: Int] = [:]
        var pos = 0
        let fill = { (st: String) in hlColor(st)?.wordFill(dark: colorScheme == .dark) }
        for (ti, t) in toks.enumerated() {
            let ns = t.text as NSString
            defer { pos += ns.length }
            if !t.strongs.isEmpty {
                // слово с номером — целиком, как в тексте чтения
                let keys = WordKey.keys(t.text, occ: &occ)
                guard let st = keys.compactMap({ marked[$0] }).first ?? skeys[ti].compactMap({ smarked[$0] }).first,
                      let col = fill(st), let ar = Range(NSRange(location: pos, length: ns.length), in: a) else { continue }
                a[ar].backgroundColor = col
            } else {
                for r in WordKey.ranges(t.text) {
                    let w = WordKey.norm(ns.substring(with: r))
                    let n = occ[w, default: 0]
                    occ[w] = n + 1
                    guard let st = marked["\(w)#\(n)"], let col = fill(st),
                          let ar = Range(NSRange(location: pos + r.location, length: r.length), in: a) else { continue }
                    a[ar].backgroundColor = col
                }
            }
        }
        return Text(a)
    }

    /// Стих с номером на карточке: компактная (длинный стих прокручивается внутри, не отнимая место у слов). Высоту
    /// задаёт невидимая копия текста (не больше 132) — карточка нужного размера сразу, без измерения после показа
    @ViewBuilder private func quoteCard(_ at: VerseAt) -> some View {
        let q = store.verseRaw(module: moduleId, book: book, chapter: at.c, verse: at.v) ?? ""
        if !Markup.plain(q).isEmpty {
            let text = (Text("\(at.v) ").font(.system(size: 12, weight: .bold)).foregroundColor(.accentColor).baselineOffset(5)
                + markedQuote(q, at: at))
                .frame(maxWidth: .infinity, alignment: .leading)
            text
                .hidden()
                .frame(maxHeight: 132, alignment: .top)
                .fixedSize(horizontal: false, vertical: true)
                .overlay {
                    ScrollView(showsIndicators: false) { text }
                        .scrollBounceBehavior(.basedOnSize)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    @ViewBuilder private func content(for source: Source, at: VerseAt) -> some View {
        if source == self.source && loading {
            HStack(spacing: 10) {
                ProgressView()
                Text("Загрузка…").foregroundStyle(.secondary)
            }
        } else if source == self.source && failed {
            if source == .vulg {
                Text("Подстрочник к Вульгате пока недоступен.").foregroundStyle(.secondary)
            } else {
                Text("Оригинальный текст пока недоступен.").foregroundStyle(.secondary)
            }
        } else if store.module(source.module) == nil {
            HStack(spacing: 10) {
                ProgressView()
                Text("Загрузка…").foregroundStyle(.secondary)
            }
        } else if let raw = store.verseRaw(module: source.module, book: book, chapter: at.c, verse: at.v),
                  hasWords(source, raw, at: at) {
            // еврейский подстрочник — справа налево: первое слово стиха у правого края
            FlowLayout(spacing: 10, rtl: source == .syn && Books.info(book)?.t != "NT") {
                if source == .vulg {
                    let vw = vulgWords(raw)
                    ForEach(Array(vw.enumerated()), id: \.offset) { i, w in vulgColumn(w, i, vw, at: at) }
                } else if source == .lxx {
                    let lw = lxxList(raw, at: at)
                    ForEach(Array(lw.enumerated()), id: \.offset) { i, w in lxxColumn(w, i, lw, at: at) }
                } else {
                    let toks = Markup.parse(raw)
                    ForEach(Array(toks.enumerated()), id: \.offset) { i, t in column(t, i, toks, at: at) }
                }
            }
        } else {
            Text("В этом подстрочнике нет такого стиха.").foregroundStyle(.secondary)
        }
    }

    /// Есть ли в стихе подстрочника хоть одно слово: стих, которого в оригинале нет (Исх 32:9 в Септуагинте), хранится
    /// пустой строкой — тогда пишем «нет такого стиха», а не показываем пустую сетку
    private func hasWords(_ source: Source, _ raw: String, at: VerseAt) -> Bool {
        switch source {
        case .vulg: return !vulgWords(raw).isEmpty
        case .lxx: return !lxxList(raw, at: at).isEmpty
        default: return !Markup.plain(raw).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    /// Коротко, что это за перевод
    private func hint(for source: Source, at: VerseAt) -> LocalizedStringKey {
        switch source {
        case .vin: return "Подстрочный перевод Нового Завета А. Винокурова."
        case .syn: return "Синодальный перевод; под словами — оригинал, чтение и номер Стронга."
        case .lxx: return Align.vinVerse(store: store, book: book, chapter: at.c, verse: at.v) != nil
            ? "Септуагинта (изд. А. Ральфса) и подстрочный перевод А. Винокурова. Под словом: чтение, перевод и номер Стронга. Нажмите на слово — откроется словарь."
            : "Септуагинта — греческий Ветхий Завет (изд. Г. Б. Свита). Под словом: чтение, значение и номер Стронга. Нажмите на слово — откроется словарь."
        case .vulg: return "Латинская Вульгата; под словами — значение и начальная форма."
        }
    }

    /// Докачать модули остальных вкладок, пока человек смотрит на первую (молча: без значка загрузки и без ошибок)
    private func prefetchTabs() async {
        for s in sources where store.module(s.module) == nil {
            if store.catalog.isEmpty { await store.loadCatalog() }
            if let e = store.catalog.first(where: { $0.id == s.module }), e.downloadable { await store.install(e) }
        }
    }

    /// Значения слов Септуагинты — заранее: для показанного стиха, пока открыта другая вкладка; на самой вкладке —
    /// для соседних, чтобы они выезжали из-под пальца без задержки (подбор идёт по словарям)
    private func prefetchLxx() async {
        guard sources.contains(.lxx) else { return }
        try? await Task.sleep(nanoseconds: 350_000_000) // сначала даём окну показаться и успокоиться после листания
        guard !Task.isCancelled, store.module(Source.lxx.module) != nil else { return }
        let verses = source == .lxx ? [neighbor(1), neighbor(-1)].compactMap { $0 } : [at]
        for x in verses {
            guard let raw = store.verseRaw(module: Source.lxx.module, book: book, chapter: x.c, verse: x.v) else { continue }
            _ = lxxList(raw, at: x)
        }
    }

    /// Ставит модуль подстрочника, если его ещё нет (Вульгата не входит в стартовый набор)
    private func ensure(_ id: String) async {
        failed = false
        guard store.module(id) == nil else { return }
        loading = true
        if store.catalog.isEmpty { await store.loadCatalog() }
        if let e = store.catalog.first(where: { $0.id == id }), e.downloadable {
            await store.install(e)
        }
        loading = false
        guard source.module == id else { return } // пока ставили, перешли на другой подстрочник — ошибку ему не приписываем
        failed = store.module(id) == nil
    }

    /// Подстрочник Винокурова для Ветхого Завета: ставит модуль или обновляет прежний (в нём был только Новый Завет)
    private func ensureVinOT() async {
        guard Align.vinOTBooks.contains(book) else { return }
        let installed = store.module("vin-interlinear")
        if installed != nil, store.verseRaw(module: "vin-interlinear", book: book, chapter: c, verse: v) != nil { return }
        if store.catalog.isEmpty { await store.loadCatalog() }
        guard let e = store.catalog.first(where: { $0.id == "vin-interlinear" }), e.downloadable else { return }
        if let m = installed, !store.hasUpdate(m) { return }
        await store.install(e)
        vinReady += 1
    }

    /// Слово Вульгаты в модуле: «форма|лемма|значение», пробелы в значении записаны «_»
    private func vulgWords(_ raw: String) -> [VulgWord] {
        // модуль отдаёт стих уже в разметке подстрочника: {значение||лемма|латинское слово}
        if raw.contains("{") {
            return Markup.parse(raw).compactMap { t in
                guard let form = t.orig else { return nil }
                return VulgWord(form: form, lemma: t.morph.first ?? "", gloss: t.text == "·" ? "" : t.text)
            }
        }
        return raw.split(separator: " ").map { cell in
            let p = cell.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            return VulgWord(form: p[0], lemma: p.count > 1 ? p[1] : "", gloss: (p.count > 2 ? p[2] : "").replacingOccurrences(of: "_", with: " "))
        }
    }

    /// Колонка слова: четыре строки одной высоты у всех слов — оригинал, чтение, перевод, номер (пустая строка
    /// остаётся пустой, но место держит: перевод у всех слов на одном уровне)
    private func cell(_ top: String, _ reading: String?, _ gloss: String, _ foot: String, guess: Bool = false, mark: WordMark? = nil) -> some View {
        let hl = hlColor(mark?.style)
        // на выделенном слове весь текст — основного цвета (белый на тёмной теме, чёрный на светлой), подписи чуть
        // бледнее: синее слово и серые подписи на цветной плашке любого цвета читались плохо
        let main: Color = hl == nil ? Color.accentColor : Color.primary
        let sub: Color = hl == nil ? Color.secondary : Color.primary.opacity(0.82)
        return VStack(spacing: 2) {
            Text(top.isEmpty ? " " : top).font(.system(size: 19, design: .serif)).foregroundStyle(main)
            // чтение русскими буквами — у греческого и еврейского; у латинского слова строки нет
            if let reading {
                Text(reading.isEmpty ? " " : reading).font(.system(size: 13)).italic().foregroundStyle(sub)
            }
            Text(gloss.isEmpty ? " " : gloss).font(.system(size: 17, weight: .semibold)).foregroundStyle(Color.primary)
            Text(foot.isEmpty ? " " : foot).font(.caption2.weight(hl == nil ? .regular : .medium)).foregroundStyle(sub)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(.quaternarySystemFill))
            if let hl { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(hl.wordFill(dark: colorScheme == .dark)) }
        }
    }

    // MARK: - Меню слова (зажать слово)

    private struct WordInfo {
        let at: VerseAt
        let src: String
        let index: Int
        let word: String
        let gloss: String
        let strongs: String
        /// какие слова текста стиха подсвечивать вместе с этим словом
        let texts: [String]
        /// и по номеру Стронга — в переводе с номерами (RST+) слово может быть другим: «Увидевший» — «Увидев»
        var strongKeys: [String] = []
    }

    private func markId(_ i: WordInfo) -> String { WordMark.id(book, i.at.c, i.at.v, i.src, i.index) }

    private func mark(_ i: WordInfo) -> WordMark? { marks.wordMark(markId(i)) }

    private func setMark(_ i: WordInfo, _ style: String?) {
        var m = marks.wordMark(markId(i)) ?? WordMark(id: markId(i), book: book, chapter: i.at.c, verse: i.at.v, src: i.src, index: i.index,
                                                       word: i.word, gloss: i.gloss, style: hlColors[0].id, texts: i.texts)
        // слова для подсветки в тексте — каждый раз заново: у выделенных раньше не было номера Стронга
        m.texts = i.texts
        m.strongKeys = i.strongKeys.isEmpty ? nil : i.strongKeys
        marks.setWordMark(m, style: style)
    }

    /// Меню по долгому нажатию на слово: копировать, выделить (цветом или жирным — и в подстрочнике, и в тексте стиха),
    /// добавить в заметки (раздел «Слова»)
    private func wordMenu<V: View>(_ view: V, _ i: WordInfo) -> some View {
        let current = mark(i)
        return view
        // слово выделили в прежней версии (без номера Стронга и пары в синодальном стихе) — дополняем пометку,
        // как только слово показалось в подстрочнике: выделять заново не нужно
        .onAppear {
            guard let m = current, m.texts != i.texts || (m.strongKeys ?? []) != i.strongKeys else { return }
            DispatchQueue.main.async { setMark(i, m.style) }
        }
        .contextMenu {
            Button {
                var t = i.word
                if !i.gloss.isEmpty { t += " — " + i.gloss }
                if !i.strongs.isEmpty { t += " (" + i.strongs + ")" }
                UIPasteboard.general.string = t
                flash(String(localized: "Слово скопировано"))
            } label: { Label("Копировать", systemImage: "doc.on.doc") }
            Menu {
                // «Нет цвета» — только когда слово уже выделено: снимает выделение
                if hlColor(current?.style) != nil {
                    Button { setMark(i, nil) } label: { Label("Нет цвета", systemImage: "circle") }
                }
                // выбранный цвет — кружок с «точкой» внутри (кольцо), остальные — сплошные
                ForEach(hlColors) { col in
                    Button { setMark(i, col.id) } label: { Label(marks.colorName(col), systemImage: current?.style == col.id ? "largecircle.fill.circle" : "circle.fill") }
                        .tint(col.color)
                }
            } label: { Label("Выделить", systemImage: "highlighter") }
            Button {
                marks.addWordNote(WordNote(book: book, chapter: i.at.c, verse: i.at.v, word: i.word, gloss: i.gloss, strongs: i.strongs, src: i.src, mod: moduleId))
                flash(String(localized: "Слово добавлено в заметки — раздел «Слова»"))
            } label: { Label("В заметки", systemImage: "note.text.badge.plus") }
        }
    }

    /// Окно слова уже открыто: нажатие на это или другое слово только закрывает его, а не открывает следующее (как в читалке)
    private func closeWordSheet() -> Bool {
        guard req.sheet != nil else { return false }
        req.sheet = nil
        return true
    }

    private func lxxList(_ raw: String, at: VerseAt) -> [LxxWord] {
        let key = "\(book):\(at.c):\(at.v):\(store.module("vin-interlinear")?.path ?? ""):\(vinReady)"
        if let w = lxxMemo.words[key] { return w }
        let w = Align.lxxWords(store: store, raw: raw, book: book, chapter: at.c, verse: at.v)
        if lxxMemo.words.count >= 6 { lxxMemo.words.removeAll() }
        lxxMemo.words[key] = w
        return w
    }

    /// Септуагинта: греческое слово, чтение, значение по словарю (бледное) и номер Стронга; нажатие — статья словаря
    private func lxxColumn(_ w: LxxWord, _ index: Int, _ all: [LxxWord], at: VerseAt) -> some View {
        var occ: [String: Int] = [:]
        for p in all[..<index] { _ = WordKey.keys(p.text, occ: &occ) }
        // в тексте чтения подсвечиваются греческое слово (текст Септуагинты) и то слово синодального стиха,
        // которое стоит за ним («Бог» под θεὸς) — номера Стронга у Септуагинты греческие, а в RST+ Ветхого Завета еврейские
        let info = WordInfo(at: at, src: Source.lxx.rawValue, index: index, word: w.text, gloss: w.gloss, strongs: w.strongs.joined(separator: " "),
                            texts: WordKey.keys(w.text, occ: &occ) + (w.synKey.map { [$0] } ?? []),
                            strongKeys: WordKey.strongKeys(all.map(\.strongs))[index])
        return wordMenu(cell(w.text, Translit.of(w.text), w.gloss, w.strongs.joined(separator: " "), guess: !w.fromVin, mark: mark(info)), info)
            .onTapGesture {
                if closeWordSheet() { return }
                guard let n = w.strongs.first else { return }
                req.openedAt = Date()
                req.open(.word(WordRequest(text: w.text, strongs: w.strongs, morph: [], book: book, chapter: at.c, verse: at.v,
                                            origWord: OrigInfo(orig: w.text, morph: nil, num: Align.strongNum(n)))))
            }
    }

    /// Вульгата — в том же виде, что Винокуров: слово, значение по словарю, начальная форма
    private func vulgColumn(_ w: VulgWord, _ index: Int, _ all: [VulgWord], at: VerseAt) -> some View {
        var occ: [String: Int] = [:]
        var occG: [String: Int] = [:]
        for p in all[..<index] {
            _ = WordKey.keys(p.form, occ: &occ)
            _ = WordKey.keys(p.gloss, occ: &occG)
        }
        let foot = w.lemma.isEmpty ? w.form.lowercased() : w.lemma
        // латинское слово (в тексте Вульгаты) и его значение — оно подобрано по словам синодального стиха,
        // так в русском тексте подсвечивается то же слово («Бог» под Deus)
        let info = WordInfo(at: at, src: Source.vulg.rawValue, index: index, word: w.form, gloss: w.gloss, strongs: "",
                            texts: WordKey.keys(w.form, occ: &occ) + WordKey.keys(w.gloss, occ: &occG))
        return wordMenu(cell(w.form, nil, w.gloss, foot, mark: mark(info)), info)
    }

    @ViewBuilder
    private func column(_ t: Token, _ index: Int, _ toks: [Token], at: VerseAt) -> some View {
        let words = t.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let tagged = t.orig != nil || !t.strongs.isEmpty
        // знаки препинания между словами — не слова; «·» у Винокурова — слово оригинала без перевода
        if tagged || words.rangeOfCharacter(from: .letters) != nil {
            // слово без оригинала (в синодальном: «я», «был», «, то») — такая же по высоте колонка, только пустая сверху
            // и снизу: слово стоит там же, где перевод у остальных
            let strongs = t.strongs.joined(separator: " ")
            let shown = words == "·" ? "" : words
            let info: WordInfo = {
                // подсвечиваются и слово перевода, и слово оригинала: в тексте чтения может быть любой из них
                // (русский текст — перевод; еврейский или греческий — оригинал)
                var occ: [String: Int] = [:]
                var occO: [String: Int] = [:]
                for p in toks[..<index] {
                    _ = WordKey.keys(p.text, occ: &occ)
                    if let o = p.orig { _ = WordKey.keys(o, occ: &occO) }
                }
                let own = WordKey.keys(t.text, occ: &occ)
                let orig = t.orig.map { WordKey.keys($0, occ: &occO) } ?? []
                return WordInfo(at: at, src: source.rawValue, index: index, word: t.orig ?? shown, gloss: t.orig == nil ? "" : shown, strongs: strongs,
                                texts: own + orig, strongKeys: WordKey.strongKeys(toks.map(\.strongs))[index])
            }()
            wordMenu(cell(t.orig ?? "", t.orig.map { Translit.of($0) } ?? "", shown, strongs, mark: mark(info)), info)
                .onTapGesture {
                    if closeWordSheet() { return }
                    guard !t.strongs.isEmpty else { return }
                    // слово оригинала и его разбор — в статье Стронга видно, какой именно формой слово стоит в этом стихе
                    // (статья — по начальной форме: «βοάω», а в стихе «ἐβόησεν»)
                    var ow: OrigInfo?
                    if let o = t.orig, let n = t.strongs.first {
                        let key = Align.strongNum(n)
                        let occ = toks[..<index].filter { $0.strongs.first.map(Align.strongNum) == key }.count
                        ow = OrigInfo(orig: o, morph: t.morph.first ?? Align.origMorph(store: store, book: book, chapter: at.c, verse: at.v, num: n, occurrence: occ), num: key)
                    }
                    let title = words.isEmpty || words == "·" ? (t.orig ?? words) : words
                    req.openedAt = Date()
                    req.open(.word(WordRequest(text: title, strongs: t.strongs, morph: t.morph, book: book, chapter: at.c, verse: at.v, origWord: ow)))
                }
        }
    }
}

/// Листание стиха пальцем. Пока палец ведёт, двигаются только готовые страницы: сдвиг хранится здесь, и окно
/// не пересобирает слова на каждом кадре
private struct VersePager<Page: View, Side: View>: View {
    /// стих на экране и сторона, откуда въезжает следующий (для стрелок сверху)
    let id: String
    let edge: Edge
    let current: Page
    /// d = 1 — следующий стих, -1 — предыдущий; ключа нет — край книги
    let sideKey: (Int) -> String?
    let side: (Int) -> Side
    let turn: (Int) -> Void

    @State private var dragX: CGFloat = 0
    @State private var width: CGFloat = 0
    /// какой сосед виден рядом
    @State private var peek = 0
    /// куда долистываем после того, как палец отпустили (пока страница доезжает), и номер этого перелистывания
    @State private var pending = 0
    @State private var turnNo = 0

    var body: some View {
        ZStack {
            current
                .id(id)
                .transition(.push(from: edge))
                .offset(x: dragX)
            if peek != 0, width > 0, let key = sideKey(peek) {
                let d = peek
                DeferredPage(key: key) { side(d) }
                    .equatable()
                    .offset(x: dragX + CGFloat(d) * width)
                    .transition(.identity)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .contentShape(Rectangle())
        // вбок — другой стих; пока палец ведёт вбок, прокрутка вверх и вниз стоит
        .gesture(VerseSwipe(moved: moved, ended: ended))
    }

    private func moved(_ dx: CGFloat) {
        // начали тянуть, пока доезжает прошлое перелистывание, — сначала заканчиваем его
        if pending != 0 { finish() }
        peek = dx < 0 ? 1 : -1
        // у начала и конца книги — упругий предел
        dragX = sideKey(peek) != nil ? dx : dx * 0.25
    }

    /// Перелистываем, если увели дальше пятой части ширины или легонько смахнули; смахнули обратно — остаёмся
    private func ended(_ dx: CGFloat, _ velocity: CGFloat) {
        let d = dx < 0 ? 1 : -1
        let quick = abs(velocity) > 250
        let sameWay = (velocity < 0) == (dx < 0)
        let go = abs(dx) > 12 && (quick ? sameWay : abs(dx) > width * 0.2)
        guard go, sideKey(d) != nil else {
            withAnimation(.snappy(duration: 0.3)) {
                dragX = 0
            } completion: {
                if dragX == 0 { peek = 0 }
            }
            return
        }
        pending = d
        turnNo += 1
        let no = turnNo
        // доезжаем до соседнего стиха, затем без анимации подменяем страницу на ту же самую — стыка не видно
        withAnimation(.snappy(duration: 0.26)) {
            dragX = CGFloat(-d) * width
        } completion: {
            if no == turnNo && pending != 0 { finish() }
        }
    }

    private func finish() {
        let d = pending
        var tr = Transaction()
        tr.disablesAnimations = true
        withTransaction(tr) {
            pending = 0
            peek = 0
            dragX = 0
            turn(d)
        }
    }
}

/// Соседняя страница собирается один раз, а не на каждом кадре движения
private struct DeferredPage<Content: View>: View, Equatable {
    let key: String
    let build: () -> Content

    nonisolated static func == (a: Self, b: Self) -> Bool { a.key == b.key }

    var body: some View { build() }
}

/// Движение вбок — системный распознаватель UIKit: начинается, только если палец пошёл больше в сторону, чем вверх
/// или вниз, и тогда прокрутка и потягивание окна вниз его не перебивают (при вертикальном движении он сразу уступает им)
private struct VerseSwipe: UIGestureRecognizerRepresentable {
    let moved: (CGFloat) -> Void
    /// сдвиг и скорость по горизонтали в момент, когда палец отпустили
    let ended: (CGFloat, CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ r: UIGestureRecognizer) -> Bool {
            guard let pan = r as? UIPanGestureRecognizer else { return true }
            let s = pan.velocity(in: pan.view)
            // очень медленное движение — скорости ещё нет, судим по сдвигу
            if s == .zero {
                let t = pan.translation(in: pan.view)
                return abs(t.x) > abs(t.y)
            }
            return abs(s.x) > abs(s.y) * 0.85
        }

        func gestureRecognizer(_ r: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let r = UIPanGestureRecognizer()
        r.maximumNumberOfTouches = 1
        r.delegate = context.coordinator
        return r
    }

    func handleUIGestureRecognizerAction(_ r: UIPanGestureRecognizer, context: Context) {
        let dx = r.translation(in: r.view).x
        switch r.state {
        case .changed:
            moved(dx)
        case .ended:
            ended(dx, r.velocity(in: r.view).x)
        case .cancelled, .failed:
            ended(0, 0)
        default:
            break
        }
    }
}

/// Слова переносятся на следующую строку, как текст
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    /// Справа налево (иврит): первое слово — у правого края, строки прижаты вправо
    var rtl = false

    /// Строки раскладки: размеры слов и ширина каждой строки (без промежутка после последнего слова)
    struct Row {
        var items: [(index: Int, size: CGSize)] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    /// Строки считаются в одном месте и для высоты, и для размещения. Раньше размещение переносило слова заново по
    /// ширине, которую ему отвели, — а она бывает на долю точки уже посчитанной (округление до пикселя). Тогда
    /// последнее слово плотной строки уходило в лишний ряд, которого нет в высоте, и наезжало на подпись под словами
    struct Cache {
        var limit: CGFloat = -1
        var rows: [Row] = []
    }

    /// допуск на округление: строка, которая вошла при подсчёте высоты, входит и при размещении
    private static let slack: CGFloat = 1

    func makeCache(subviews: Subviews) -> Cache { Cache() }

    func updateCache(_ cache: inout Cache, subviews: Subviews) { cache = Cache() }

    private func rows(_ subviews: Subviews, _ limit: CGFloat, _ cache: inout Cache) -> [Row] {
        if cache.limit == limit { return cache.rows }
        var out: [Row] = [Row()]
        for (i, s) in subviews.enumerated() {
            let sz = s.sizeThatFits(.unspecified)
            let last = out[out.count - 1]
            if !last.items.isEmpty && last.width + spacing + sz.width > limit + Self.slack {
                out.append(Row())
            }
            var r = out[out.count - 1]
            r.width += (r.items.isEmpty ? 0 : spacing) + sz.width
            r.height = max(r.height, sz.height)
            r.items.append((i, sz))
            out[out.count - 1] = r
        }
        cache.limit = limit
        cache.rows = out
        return out
    }

    private func height(_ rs: [Row]) -> CGFloat {
        rs.reduce(CGFloat(0)) { $0 + $1.height } + spacing * CGFloat(max(0, rs.count - 1))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let maxW = proposal.width ?? .infinity
        let rs = rows(subviews, maxW, &cache)
        // ширина — по самой длинной строке: иначе блок целиком съезжал влево (отступы менялись от перевода к переводу);
        // справа налево — на всю ширину: строки прижаты к правому краю контейнера
        let w = rs.map(\.width).max() ?? 0
        return CGSize(width: rtl && maxW.isFinite ? maxW : min(w, maxW), height: height(rs))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) {
        // те же строки, что при подсчёте высоты: переносы — по ширине, предложенной блоку (по ней считалась высота),
        // а не по отведённой (она бывает уже — по самой длинной строке, с округлением)
        let offered = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? 0
        let limit = max(bounds.width, offered)
        var y = bounds.minY
        for r in rows(subviews, limit, &cache) {
            var x = rtl ? bounds.maxX : bounds.minX
            for it in r.items {
                let px = rtl ? x - it.size.width : x
                subviews[it.index].place(at: CGPoint(x: px, y: y), proposal: ProposedViewSize(it.size))
                x += rtl ? -(it.size.width + spacing) : it.size.width + spacing
            }
            y += r.height + spacing
        }
    }
}

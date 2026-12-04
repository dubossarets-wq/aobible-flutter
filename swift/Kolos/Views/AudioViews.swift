import AVKit
import MediaPlayer
import SwiftUI

/// Мини-проигрыватель над нижним меню: стих, пауза, стих назад/вперёд, скорость, таймер сна, закрыть
struct AudioBar: View {
    @EnvironmentObject private var audio: AudioEngine
    @State private var expanded = false

    private func clock(_ s: Int) -> String {
        String(format: "%d:%02d", s / 60, s % 60)
    }

    var body: some View {
        if let c = audio.current {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(Books.info(c.book)?.short.replacingOccurrences(of: ".", with: "") ?? c.book) \(c.chapter):\(c.verse)")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                    AudioClockReader(clock: audio.clock) {
                        Text((audio.pack?.reader ?? audio.pack?.name ?? "") + (audio.sleepLeft.map { " · сон \(clock($0))" } ?? (audio.sleepAtChapterEnd ? " · сон до конца главы" : "")))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                Button { audio.previousVerse() } label: { Image(systemName: "backward.fill") }
                    .accessibilityLabel("Стих назад")
                Button { audio.toggle() } label: { Image(systemName: audio.playing ? "pause.fill" : "play.fill").font(.title3) }
                    .accessibilityLabel(audio.playing ? "Пауза" : "Слушать")
                Button { audio.nextVerse() } label: { Image(systemName: "forward.fill") }
                    .accessibilityLabel("Стих вперёд")
                Menu {
                    Menu {
                        ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { r in
                            Button {
                                audio.rate = Float(r)
                            } label: {
                                if Double(audio.rate) == r { Label("\(r, specifier: "%g")×", systemImage: "checkmark") } else { Text("\(r, specifier: "%g")×") }
                            }
                        }
                    } label: { Label("Скорость", systemImage: "speedometer") }
                    Menu {
                        Button("До конца главы") { audio.setSleepAtChapterEnd() }
                        ForEach([5, 10, 15, 30, 45, 60, 90, 120], id: \.self) { m in
                            Button("\(m) мин") { audio.setSleep(minutes: m) }
                        }
                        if audio.sleepLeft != nil || audio.sleepAtChapterEnd {
                            Button("Выключить таймер", role: .destructive) { audio.setSleep(minutes: nil) }
                                .tint(.red)
                        }
                    } label: { Label("Таймер сна", systemImage: "moon.zzz") }
                    // красным и значок: акцент приложения иначе красил крестик в синий
                    Button(role: .destructive) { audio.stop() } label: { Label("Закрыть", systemImage: "xmark") }
                        .tint(.red)
                } label: { Image(systemName: "ellipsis.circle") }
            }
            .padding(.horizontal, 18)
            .contentShape(Rectangle())
            .onTapGesture { expanded = true }
            .fullScreenCover(isPresented: $expanded) { AudioFullView() }
        }
    }
}

/// Системная громкость: ползунок рисуем сами (без кружка), а звук меняет скрытый MPVolumeView — так делает Apple Music
@MainActor
final class SystemVolume: ObservableObject {
    @Published var value: Double = Double(AVAudioSession.sharedInstance().outputVolume)
    fileprivate weak var host: MPVolumeView?
    private var obs: NSKeyValueObservation?

    init() {
        try? AVAudioSession.sharedInstance().setActive(true)
        obs = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] _, change in
            guard let v = change.newValue else { return }
            Task { @MainActor in self?.value = Double(v) }
        }
    }

    func set(_ v: Double) {
        value = v
        (host?.subviews.first { $0 is UISlider } as? UISlider)?.value = Float(v)
    }
}

/// Невидимый MPVolumeView: без него система не даёт менять громкость
private struct VolumeHost: UIViewRepresentable {
    let volume: SystemVolume

    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 1, height: 1))
        v.showsRouteButton = false
        v.alpha = 0.01
        volume.host = v
        return v
    }

    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}

private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView(frame: .zero)
        v.tintColor = UIColor.white.withAlphaComponent(0.55)
        v.activeTintColor = .white
        v.prioritizesVideoDevices = false
        return v
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}

/// Тонкий ползунок без кружка, как в Apple Music, с поведением стеклянных ползунков iOS 26 (без самого стекла):
/// палец лёг — полоса пружинисто вырастает целиком (шире и толще, с лёгким отскоком); палец ушёл за край — полоса
/// тянется за ним резинкой и чуть сплющивается; отпустили — пружинит назад. Место в строке то же (вокруг ничего не
/// сдвигается). Палец ведёт от текущего значения: касание не перескакивает в точку под пальцем. Пока палец ведёт,
/// значение живёт здесь — перерисовывается только сам ползунок
private struct SlimBar: View {
    /// на сколько полоса вырастает в каждую сторону под пальцем (подписи и значки по бокам расходятся на столько же)
    static let growX: CGFloat = 8
    static let press = Animation.spring(response: 0.3, dampingFraction: 0.58)
    static let release = Animation.spring(response: 0.45, dampingFraction: 0.55)

    let value: Double
    var onChange: (Double) -> Void = { _ in }
    var onHold: (Bool) -> Void = { _ in }
    /// растяжение за край (пт; минус — влево): подписи по бокам едут за полосой
    var onStretch: (CGFloat) -> Void = { _ in }
    var onEnd: (Double) -> Void = { _ in }
    @State private var drag: Double?
    @State private var start: Double = 0
    @State private var held = false
    @State private var stretch: CGFloat = 0
    /// у какого края значение (-1, 0, 1): дошёл до края — толчок, как у системных ползунков
    @State private var edge = 0

    /// Резинка: чем дальше палец за краем, тем меньше полоса за ним успевает (не больше ~28 пт)
    static func rubber(_ x: CGFloat) -> CGFloat {
        let d: CGFloat = 28
        let r = d * (1 - 1 / (abs(x) / d * 0.8 + 1))
        return x < 0 ? -r : r
    }

    var body: some View {
        GeometryReader { g in
            let v = min(1, max(0, drag ?? value))
            let s = abs(stretch)
            let w: CGFloat = g.size.width + (held ? Self.growX * 2 : 0) + s
            let h: CGFloat = (held ? 14 : 6) * (1 - min(0.3, s / 90))
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(held ? 0.28 : 0.22))
                Capsule().fill(.white.opacity(held ? 1 : 0.88)).frame(width: max(h, w * v))
            }
            .frame(width: w, height: h)
            .position(x: g.size.width / 2 + stretch / 2, y: g.size.height / 2)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { d in
                        if drag == nil {
                            start = value
                            edge = EdgeHaptic.side(value, 0...1)
                            EdgeHaptic.prepare()
                            withAnimation(Self.press) { held = true }
                            onHold(true)
                        }
                        let raw = start + d.translation.width / max(1, g.size.width)
                        let over: CGFloat = raw > 1 ? (raw - 1) * g.size.width : raw < 0 ? raw * g.size.width : 0
                        let st = Self.rubber(over)
                        if st != stretch {
                            stretch = st
                            onStretch(st)
                        }
                        let nv = min(1, max(0, raw))
                        let e = EdgeHaptic.side(nv, 0...1)
                        if e != 0 && e != edge { EdgeHaptic.tap() }
                        edge = e
                        drag = nv
                        onChange(nv)
                    }
                    .onEnded { _ in
                        let nv = drag ?? value
                        withAnimation(Self.release) {
                            held = false
                            stretch = 0
                            drag = nil
                        }
                        onStretch(0)
                        onHold(false)
                        onEnd(nv)
                    }
            )
        }
        .frame(height: 26)
    }
}

/// Перемотка: ползунок и время по бокам. Пока палец на ползунке, время крупнее и ярче и расходится вместе с полосой
/// (а за край — едет за ней); запись перематывается, когда палец отпустили
private struct PlayerProgress: View {
    @EnvironmentObject private var audio: AudioEngine
    let label: String
    let onSeek: () -> Void
    @State private var scrub: Double?
    @State private var held = false
    @State private var stretch: CGFloat = 0

    private func clock(_ s: Double) -> String {
        let v = Int(max(0, s))
        return String(format: "%d:%02d", v / 60, v % 60)
    }

    var body: some View {
        AudioClockReader(clock: audio.clock) {
            let total = max(1, audio.chapterDur)
            let pos = scrub ?? audio.chapterPos
            VStack(spacing: 2) {
                SlimBar(value: pos / total,
                        onChange: { scrub = $0 * total },
                        onHold: { h in withAnimation(h ? SlimBar.press : SlimBar.release) { held = h } },
                        onStretch: { st in
                            if st == 0 { withAnimation(SlimBar.release) { stretch = 0 } } else { stretch = st }
                        },
                        onEnd: { v in
                            audio.seek(to: v * total)
                            onSeek()
                            // пока запись не дошла до нового места, держим ползунок там, куда его отпустили
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if !held { scrub = nil } }
                        })
                times(pos)
            }
        }
    }

    private func times(_ pos: Double) -> some View {
        let k: CGFloat = held ? 1.22 : 1
        let gx: CGFloat = held ? SlimBar.growX : 0
        return HStack {
            Text(clock(pos))
                .scaleEffect(k, anchor: .topLeading)
                .offset(x: -gx + min(0, stretch))
            Spacer()
            Text(label)
                .scaleEffect(k, anchor: .top)
                .offset(x: stretch / 2)
            Spacer()
            Text("−" + clock(max(0, audio.chapterDur - pos)))
                .scaleEffect(k, anchor: .topTrailing)
                .offset(x: gx + max(0, stretch))
        }
        .font(.caption2.weight(.medium).monospacedDigit())
        .foregroundStyle(.white.opacity(held ? 0.95 : 0.55))
        // полоса стала толще на 8 — подписи опускаются на половину, чтобы не налезать
        .offset(y: held ? 4 : 0)
    }
}

/// Громкость: значки по бокам стоят точно напротив ползунка; пока палец на полосе — крупнее и расходятся вместе с ней.
/// Отдельный вид — при движении перерисовывается только он
private struct VolumeRow: View {
    @ObservedObject var volume: SystemVolume
    @State private var held = false
    @State private var stretch: CGFloat = 0

    var body: some View {
        let k: CGFloat = held ? 1.25 : 1
        let gx: CGFloat = held ? SlimBar.growX : 0
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: "speaker.fill").font(.system(size: 12)).foregroundStyle(.white.opacity(held ? 0.9 : 0.55)).frame(width: 18)
                .scaleEffect(k)
                .offset(x: -gx + min(0, stretch))
            SlimBar(value: volume.value, onChange: { volume.set($0) },
                    onHold: { h in withAnimation(h ? SlimBar.press : SlimBar.release) { held = h } },
                    onStretch: { st in
                        if st == 0 { withAnimation(SlimBar.release) { stretch = 0 } } else { stretch = st }
                    })
            Image(systemName: "speaker.wave.3.fill").font(.system(size: 12)).foregroundStyle(.white.opacity(held ? 0.9 : 0.55)).frame(width: 22)
                .scaleEffect(k)
                .offset(x: gx + max(0, stretch))
        }
        .frame(height: 26)
    }
}

/// Слова песни, как в Apple Music: звучащий стих — у верха, крупно и ярко; остальные на 10 % меньше, тусклее и размыты
/// (дальние — сильнее). Сменился стих — он сначала светлеет на месте, потом строки уезжают вверх стопкой, одна за
/// другой. Человек листает сам — размытие снимается со всех и стихи сами не уезжают, пока он не нажмёт на стих.
/// Длинный стих набирается мельче — целиком помещается в окно
private struct LyricsView: View, Equatable {
    /// Перерисовка проигрывателя (громкость, кнопки, таймер) не трогает слова: они зависят только от главы и стиха
    static func == (a: LyricsView, b: LyricsView) -> Bool {
        a.key == b.key && a.active == b.active && a.follow == b.follow && a.interlinear == b.interlinear && a.verses.count == b.verses.count
    }

    let verses: [Verse]
    let active: Int
    /// глава и перевод: сменились — всё перемеряем и встаём на звучащий стих
    let key: String
    /// перевод — подстрочник: стих столбиками «перевод / оригинал»
    var interlinear = false
    /// растёт, когда человек сам выбрал место (кнопки, перемотка, глава): снова следим за звучащим стихом
    let follow: Int
    let onTap: (Int) -> Void

    /// Память строк: размеры шрифта и текст без разметки считаются один раз на главу и размер окна
    private final class Box {
        var heights: [Int: CGFloat] = [:]
        var fonts: [Int: CGFloat] = [:]
        var plain: [Int: String] = [:]
        var fontKey = ""
        var offset: CGFloat = 0
    }

    @State private var pos = ScrollPosition(idType: Int.self)
    @State private var browsing = false
    /// стопка: на сколько строки ещё не доехали и с какой строки начинается задержка
    @State private var lag: CGFloat = 0
    @State private var lagFrom = 0
    @State private var size: CGSize = .zero
    @State private var box = Box()

    /// звучащий стих стоит на этой высоте от верха окна — над ним виден хвост прошлого
    private static let topGap: CGFloat = 62
    private static let spacing: CGFloat = 4
    /// поля вокруг текста внутри строки — размытию есть куда растечься, края не обрезаются
    private static let padH: CGFloat = 28
    private static let padV: CGFloat = 10
    private static let shrink: CGFloat = 0.9
    private static let fullSize: CGFloat = 31
    /// Одно плавное движение без отскока на всё: подъём строк, рост звучащего стиха, размытие соседей
    private static let glideAnim: Animation = .spring(duration: 0.7, bounce: 0)
    private static let lagStep = 0.045
    private static let lagMax = 0.32

    var body: some View {
        let ai = verses.firstIndex { $0.num == active } ?? 0
        let fk = "\(key)|\(Int(size.width))|\(Int(size.height))"
        if box.fontKey != fk {
            box.fontKey = fk
            box.fonts = [:]
            box.plain = [:]
        }
        return list(ai)
    }

    private func list(_ ai: Int) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: Self.spacing) {
                ForEach(Array(verses.enumerated()), id: \.element.id) { i, v in
                    line(v, i: i, on: v.num == active, dist: abs(i - ai))
                }
            }
            .scrollTargetLayout()
            .padding(.top, Self.topGap)
            .padding(.bottom, max(300, size.height))
        }
        .scrollPosition($pos)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in box.offset = y }
        // палец повёл список — размытие снимается, стихи сами не уезжают
        .onScrollPhaseChange { _, phase in
            if phase == .interacting && !browsing { browsing = true }
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.1),
                                     .init(color: .black, location: 0.84), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .onChange(of: active) { old, new in
            guard !browsing else { return }
            move(from: old, to: new)
        }
        .onChange(of: follow) { _, _ in
            browsing = false
            glide(to: active)
        }
        .task(id: "\(key)|\(Int(size.width))|\(Int(size.height))") {
            browsing = false
            // строки сначала измеряются, потом встаём на звучащий стих
            try? await Task.sleep(nanoseconds: 50_000_000)
            jump(to: active)
        }
    }

    /// Текст стиха: обычный — одним абзацем; подстрочник — столбиками, размер подобран так, чтобы стих был виден целиком
    @ViewBuilder private func verseText(_ v: Verse) -> some View {
        if interlinear {
            let num = v.num
            InterlinearVerse(verse: v, fontSize: ilFontSize(v), fontFamily: "system", fontWeight: 700, lineHeight: 1.45,
                             showNumber: true, numberColor: .white.opacity(0.6), textColor: .white, accent: .white,
                             showGloss: true, showOrig: true, showStrong: false,
                             onTap: { _, _ in tapped(num) }, onDouble: { _ in }, onLong: { _ in }, selecting: true)
        } else {
            let text = plain(v)
            let f: CGFloat = fontSize(v.num, "\(v.num)\u{2009}" + text)
            // выражение разбито на части: целиком компилятор не успевает вывести типы
            let numSize: CGFloat = (f * 0.55).rounded()
            let numRise: CGFloat = (f * 0.39).rounded()
            let number: Text = Text("\(v.num)")
                .font(.system(size: numSize, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.6))
                .baselineOffset(numRise)
            let words: Text = Text("\u{2009}" + text).font(.system(size: f, weight: .bold))
            number + words
        }
    }

    private func line(_ v: Verse, i: Int, on: Bool, dist: Int) -> some View {
        let scale: CGFloat = on ? 1 : Self.shrink
        let fade: Double = on ? 1 : 0.38
        // дальше 5-го соседа размытие одно и то же — у дальних строк при смене стиха ничего не меняется и не считается
        let near: Int = min(dist, 6)
        let blur: CGFloat = browsing || on ? 0 : CGFloat(min(6, 2.4 + Double(max(0, near - 1)) * 0.9))
        let delay: Double = i > lagFrom ? min(Self.lagMax, Double(i - lagFrom) * Self.lagStep) : 0
        let lagAnim: Animation = Self.glideAnim.delay(delay)
        let num = v.num
        let shaped = verseText(v)
            .frame(maxWidth: .infinity, alignment: .leading)
            .scaleEffect(scale, anchor: .topLeading)
            .padding(.horizontal, Self.padH)
            .padding(.vertical, Self.padV)
            .onGeometryChange(for: CGFloat.self) { g in g.size.height } action: { h in box.heights[num] = h }
        let styled = shaped
            .opacity(fade)
            .blur(radius: blur)
            // и размытие соседей меняется плавно вместе с движением (раньше у них оно перескакивало)
            .animation(Self.glideAnim.delay(delay), value: near)
            .animation(.easeOut(duration: 0.25), value: browsing)
        return styled
            .offset(y: lag)
            .animation(lagAnim, value: lag)
            .contentShape(Rectangle())
            .onTapGesture { tapped(num) }
            .id(num)
    }

    private func tapped(_ num: Int) {
        let was = browsing
        browsing = false
        if num == active {
            if was { glide(to: num) }
        } else {
            onTap(num)
        }
    }

    private func plain(_ v: Verse) -> String {
        if let t = box.plain[v.num] { return t }
        let t = Markup.plain(v.text)
        box.plain[v.num] = t
        return t
    }

    /// Самый крупный размер (до 31), при котором стих целиком помещается под верхней строкой окна
    private func fontSize(_ num: Int, _ text: String) -> CGFloat {
        if let f = box.fonts[num] { return f }
        let w = size.width - 2 * Self.padH
        // снизу окно затухает (последние 16 %) — стих должен кончаться выше
        let avail = size.height * 0.84 - Self.topGap - 8
        guard w > 60, avail > 60 else { return Self.fullSize }
        let k = num
        var f = Self.fullSize
        while f > 15 {
            let a = NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: f, weight: .bold)])
            let h = a.boundingRect(with: CGSize(width: w, height: .greatestFiniteMagnitude),
                                   options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil).height
            if h * 1.06 <= avail { break }
            f -= 2
        }
        box.fonts[k] = f
        return f
    }

    /// Подстрочник: самый крупный размер (до 26), при котором все столбики стиха помещаются под верхней строкой окна
    private func ilFontSize(_ v: Verse) -> CGFloat {
        if let f = box.fonts[v.num] { return f }
        let w = size.width - 2 * Self.padH
        let avail = size.height * 0.84 - Self.topGap - 8
        guard w > 60, avail > 60 else { return 22 }
        let k = v.num
        var f: CGFloat = 26
        while f > 11 {
            let h = InterlinearVerse.height(v.text, num: v.num, size: f, width: w, family: "system", weight: 700)
            if h * 1.05 <= avail { break }
            f -= 1
        }
        box.fonts[k] = f
        return f
    }

    /// Куда прокрутить, чтобы текст стиха встал на свою высоту (по измеренным строкам; не все измерены — нет)
    private func target(_ n: Int) -> CGFloat? {
        var y = Self.padV
        for v in verses {
            if v.num == n { return y }
            guard let h = box.heights[v.num] else { return nil }
            y += h + Self.spacing
        }
        return nil
    }

    private func jump(to n: Int) {
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            lag = 0
            if let y = target(n) { pos.scrollTo(y: y) } else { pos.scrollTo(id: n, anchor: .top) }
        }
    }

    private func glide(to n: Int) {
        withAnimation(.smooth(duration: 0.5)) {
            if let y = target(n) { pos.scrollTo(y: y) } else { pos.scrollTo(id: n, anchor: .top) }
        }
    }

    /// Соседний стих: список встаёт на место сразу, а строки остаются там, где были, и догоняют одна за другой
    private func move(from old: Int, to new: Int) {
        guard let y = target(new) else { return glide(to: new) }
        let d = y - box.offset
        guard abs(d) > 0.5 else { return }
        guard abs(d) < max(200, size.height * 1.2) else { return glide(to: new) }
        lagFrom = min(verses.firstIndex { $0.num == old } ?? 0, verses.firstIndex { $0.num == new } ?? 0)
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            pos.scrollTo(y: y)
            lag = d
        }
        // строки трогаются со следующего кадра: кадр со сдвигом успевает показаться, и движение не перескакивает
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0 / 60) { lag = 0 }
    }
}

/// Раскрытый проигрыватель — как экран слов в Apple Music: сверху обложка с названием, звёздочка и меню; в середине
/// текст главы как слова песни (звучащий стих — крупно и ярко, остальные размыты; нажатие — перемотка к стиху);
/// тонкий ползунок со временем; перемотка и пауза; громкость; внизу — слова, AirPlay и список
struct AudioFullView: View {
    @EnvironmentObject private var audio: AudioEngine
    @EnvironmentObject private var store: ModuleStore
    @EnvironmentObject private var marks: MarksStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openVerse) private var openVerse
    @StateObject private var volume = SystemVolume()
    @State private var lyrics = true
    /// растёт, когда человек сам выбрал место: слова снова следят за звучащим стихом
    @State private var follow = 0
    /// окно тянут вниз за полоску или шапку
    @State private var pull: CGFloat = 0
    @State private var packs: [AudioPack] = []
    @State private var showChapters = false
    /// Открытый выбор перевода текста или озвучки
    @State private var picker: PickerKind?
    /// глава перевода по сети пришла — слова перечитываются
    @State private var loaded = 0
    /// Текст главы читается из базы один раз, а не при каждой перерисовке проигрывателя
    @State private var memo = ChapterMemo()

    private final class ChapterMemo {
        var key = ""
        var verses: [Verse] = []
    }

    private func chapterVerses(_ c: Place, _ key: String) -> [Verse] {
        if memo.key != key {
            memo.key = key
            memo.verses = store.verses(module: textId, book: c.book, chapter: c.chapter)
        }
        return memo.verses
    }

    private enum PickerKind: Identifiable {
        case text, audio
        var id: Int { self == .text ? 0 : 1 }
    }

    private func clock(_ s: Double) -> String {
        let v = Int(max(0, s))
        return String(format: "%d:%02d", v / 60, v % 60)
    }

    /// Перевод текста: выбранный; если в нём нет звучащей книги (OSHB — только Ветхий Завет, а звучит Новый), —
    /// перевод самой записи, затем любой на языке записи, затем первый, где эта книга есть: текст не пустой
    private var textId: String {
        let wanted = audio.textModule.isEmpty ? audio.moduleId : audio.textModule
        guard let c = audio.current else { return wanted }
        func has(_ id: String) -> Bool { store.module(id)?.books.contains { $0.id == c.book } ?? false }
        if has(wanted) { return wanted }
        if let t = audio.pack?.translation, has(t) { return t }
        let list = store.bibles.filter { !$0.interlinear && $0.books.contains { $0.id == c.book } }
        return (list.first { $0.language == audio.pack?.language } ?? list.first)?.id ?? wanted
    }

    private var routeName: String? {
        guard let port = AVAudioSession.sharedInstance().currentRoute.outputs.first else { return nil }
        switch port.portType {
        case .builtInSpeaker, .builtInReceiver: return nil
        default: return port.portName
        }
    }

    var body: some View {
        ZStack {
            // углы скругляются, пока окно тянут вниз (фон — на весь экран, со строкой состояния)
            LinearGradient(colors: [Color(hex: 0x14395C), Color(hex: 0x0E2238), Color(hex: 0x0A121C)], startPoint: .topTrailing, endPoint: .bottomLeading)
                .clipShape(RoundedRectangle(cornerRadius: pull > 0 ? 44 : 0, style: .continuous))
                .ignoresSafeArea()
            if let c = audio.current {
                VStack(spacing: 0) {
                    // полоска и шапка: потянуть вниз — проигрыватель сворачивается
                    VStack(spacing: 0) {
                        Capsule().fill(.white.opacity(0.35)).frame(width: 40, height: 5).padding(.top, 6).padding(.bottom, 20)
                        header(c)
                    }
                    .contentShape(Rectangle())
                    .gesture(pullDown)
                    if lyrics {
                        let lk = "\(textId)|\(c.book)|\(c.chapter)|\(loaded)"
                        LyricsView(verses: chapterVerses(c, lk), active: c.verse, key: lk,
                                   interlinear: store.module(textId)?.interlinear == true, follow: follow) { audio.seekVerse($0) }
                            .equatable()
                            .padding(.horizontal, -28)
                            .padding(.top, 4)
                    } else {
                        Spacer(minLength: 0)
                        artwork(c)
                        Spacer(minLength: 0)
                    }
                    pickersRow.padding(.top, 10)
                    PlayerProgress(label: store.module(textId)?.shortName ?? "") { follow += 1 }.padding(.top, 14)
                    controls.padding(.top, 26)
                    VolumeRow(volume: volume).padding(.top, 30)
                    bottomRow(c).padding(.top, 26)
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 14)
            } else {
                ContentUnavailableView("Ничего не звучит", systemImage: "headphones")
            }
        }
        .foregroundStyle(.white)
        // потянули вниз — окно едет за пальцем, под ним видно приложение
        .offset(y: pull)
        .preferredColorScheme(.dark)
        // свой цвет акцента — белый: значки в меню совпадают с подписями, а не синие
        .tint(.white)
        .background(VolumeHost(volume: volume).frame(width: 1, height: 1))
        .sheet(item: $picker) { kind in pickerSheet(kind) }
        .presentationBackground(.clear)
        .task {
            guard let c = audio.current else { return }
            packs = await audio.allPacks(store).filter { $0.has(c.book, c.chapter) }
        }
        // перевод по сети (API.Bible): главы ещё нет на телефоне — загрузить и показать
        .task(id: "\(textId)|\(audio.current?.book ?? "")|\(audio.current?.chapter ?? 0)") {
            guard let c = audio.current, store.module(textId)?.online == true, !store.hasChapter(textId, c.book, c.chapter) else { return }
            try? await store.loadOnlineChapter(textId, c.book, c.chapter)
            loaded += 1
        }
    }

    private func bookName(_ c: Place) -> String {
        Books.info(c.book)?.name ?? c.book
    }

    /// Обложка — сам логотип «Колос», обрезанный скруглённым квадратом (без своей плитки вокруг: внутри был виден квадрат)
    private func cover(_ size: CGFloat, _ c: Place) -> some View {
        Image("Logo")
            .resizable()
            .scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }

    private func header(_ c: Place) -> some View {
        HStack(spacing: 14) {
            cover(64, c)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(bookName(c)) \(c.chapter):\(c.verse)").font(.headline.weight(.bold)).lineLimit(1)
                Text(audio.pack?.reader ?? audio.pack?.name ?? "").font(.subheadline).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
            }
            Spacer(minLength: 8)
            let key = MarksStore.key(c.book, c.chapter, c.verse)
            Button {
                marks.toggleFavorite(c.book, c.chapter, c.verse, text: store.verseText(module: textId, book: c.book, chapter: c.chapter, verse: c.verse) ?? "")
            } label: {
                Image(systemName: marks.isFavorite(key) ? "star.fill" : "star").font(.title3).frame(width: 36, height: 44)
                    .foregroundStyle(.white.opacity(0.75))
            }
            Menu {
                Button { dismiss(); openVerse(c.book, c.chapter, c.verse) } label: { Label("К тексту", systemImage: "book") }
                Button(role: .destructive) { audio.stop(); dismiss() } label: { Label("Закрыть", systemImage: "xmark") }
                    .tint(.red)
            } label: {
                Image(systemName: "ellipsis").font(.title3).frame(width: 36, height: 44)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
    }

    private func artwork(_ c: Place) -> some View {
        cover(300, c)
            .shadow(color: .black.opacity(0.4), radius: 20, y: 10)
    }

    /// Свернуть: тянут вниз за полоску или шапку; отпустили ниже или резко смахнули — окно закрывается
    private var pullDown: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .global)
            .onChanged { g in pull = max(0, g.translation.height) }
            .onEnded { g in
                if g.translation.height > 110 || g.predictedEndTranslation.height > 300 {
                    dismiss()
                } else {
                    withAnimation(.snappy(duration: 0.3)) { pull = 0 }
                }
            }
    }

    /// Перевод текста и озвучка — одной строкой на всю ширину, две кнопки; выбор — в листе, где названия видны целиком
    private var pickersRow: some View {
        // две стеклянные плашки одним контейнером: стекло живое (отзывается на касание) и рисуется за один проход
        GlassEffectContainer(spacing: 10) {
            HStack(spacing: 10) {
                pickerButton("text.alignleft", "Текст", store.module(textId)?.name ?? "") { picker = .text }
                pickerButton("headphones", "Озвучка", audio.pack?.reader ?? audio.pack?.name ?? "") { picker = .audio }
            }
        }
    }

    private func pickerButton(_ icon: String, _ caption: LocalizedStringKey, _ name: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.body.weight(.semibold)).frame(width: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(caption).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                    Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold)).foregroundStyle(.white.opacity(0.5))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity)
            .contentShape(Capsule())
            .glassEffect(.regular.interactive(), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    /// Лист выбора: название крупно, полное описание под ним (переносится, не обрезается), выбранный — с галочкой
    @ViewBuilder private func pickerSheet(_ kind: PickerKind) -> some View {
        NavigationStack {
            Group {
            if kind == .text {
                // то же окно, что выбор перевода в читалке: язык, избранные со звёздочкой, остальные; переводы без
                // звучащей книги видны, но бледные и не выбираются
                TranslationPicker(current: textId, book: audio.current?.book) { id in
                    audio.textModule = id
                    picker = nil
                }
            } else {
                List {
                    ForEach(packs, id: \.id) { p in
                        optionRow(p.title, p.reader ?? "", selected: p.id == audio.pack?.id) {
                            audio.switchPack(p)
                            picker = nil
                        }
                    }
                }
            }
            }
            .navigationTitle(kind == .text ? "Перевод текста" : "Озвучка")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { picker = nil } }
            }
        }
        .preferredColorScheme(.dark)
        .tint(.white)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func optionRow(_ title: String, _ subtitle: String, selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.body.weight(.semibold)).multilineTextAlignment(.leading)
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 8)
                if selected { Image(systemName: "checkmark").font(.body.weight(.semibold)) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Три кнопки на равных расстояниях друг от друга
    private var controls: some View {
        HStack(spacing: 0) {
            Button { audio.previousVerse(); follow += 1 } label: { Image(systemName: "backward.fill").font(.system(size: 34)) }
                .frame(maxWidth: .infinity)
            Button { audio.toggle() } label: { Image(systemName: audio.playing ? "pause.fill" : "play.fill").font(.system(size: 48)).frame(width: 60) }
                .frame(maxWidth: .infinity)
            Button { audio.nextVerse(); follow += 1 } label: { Image(systemName: "forward.fill").font(.system(size: 34)) }
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    /// Круглая стеклянная кнопка; включённая — стекло подкрашено, значок ярче
    private func roundIcon(_ icon: String, active: Bool = false) -> some View {
        Image(systemName: icon)
            .font(.title3)
            .foregroundStyle(.white.opacity(active ? 1 : 0.7))
            .frame(width: 52, height: 52)
            .contentShape(Circle())
            .glassEffect(.regular.tint(active ? Color.white.opacity(0.22) : nil).interactive(), in: Circle())
            .animation(.smooth(duration: 0.3), value: active)
    }

    /// Нижний ряд: слова, скорость, таймер сна, AirPlay, главы — кнопки одного вида
    private func bottomRow(_ c: Place) -> some View {
        GlassEffectContainer(spacing: 12) { bottomButtons(c) }
    }

    private func bottomButtons(_ c: Place) -> some View {
        HStack(alignment: .top, spacing: 0) {
            Button { lyrics.toggle() } label: { roundIcon(lyrics ? "quote.bubble.fill" : "quote.bubble", active: lyrics) }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
            Menu {
                ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { r in
                    Button {
                        audio.rate = Float(r)
                    } label: {
                        if Double(audio.rate) == r { Label("\(r, specifier: "%g")×", systemImage: "checkmark") } else { Text("\(r, specifier: "%g")×") }
                    }
                }
            } label: {
                roundIcon("speedometer", active: audio.rate != 1)
            }
            .frame(maxWidth: .infinity)
            Menu {
                Button("До конца главы") { audio.setSleepAtChapterEnd() }
                ForEach([5, 10, 15, 30, 45, 60, 90, 120], id: \.self) { m in
                    Button("\(m) мин") { audio.setSleep(minutes: m) }
                }
                if audio.sleepLeft != nil || audio.sleepAtChapterEnd {
                    Button("Выключить таймер", role: .destructive) { audio.setSleep(minutes: nil) }
                }
            } label: {
                roundIcon("moon.zzz", active: audio.sleepLeft != nil || audio.sleepAtChapterEnd)
            }
            .frame(maxWidth: .infinity)
            VStack(spacing: 4) {
                RoutePicker().frame(width: 34, height: 34).frame(width: 52, height: 52)
                    .glassEffect(.regular.interactive(), in: Circle())
                if let r = routeName {
                    Text(r).font(.caption2).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity)
            // главы книги: нажали — выбрать, и озвучка переходит на неё
            Button { showChapters = true } label: { roundIcon("list.bullet", active: showChapters) }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                // лист снизу, а не всплывающее окно: оно сливалось со стеклом кнопок ряда
                .sheet(isPresented: $showChapters) { chaptersSheet(c) }
        }
    }

    /// Главы книги: круглые кнопки сеткой, звучащая глава — залита; нажали — озвучка переходит на неё
    private func chaptersSheet(_ c: Place) -> some View {
        let nums = (audio.pack?.chapters.keys.compactMap { k -> Int? in
            k.hasPrefix(c.book + ".") ? Int(k.dropFirst(c.book.count + 1)) : nil
        } ?? []).sorted()
        return NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 54, maximum: 64), spacing: 12)], spacing: 12) {
                    ForEach(nums, id: \.self) { n in
                        chapterButton(n, on: n == c.chapter)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .navigationTitle(bookName(c))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { showChapters = false } }
            }
        }
        .preferredColorScheme(.dark)
        .tint(.white)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func chapterButton(_ n: Int, on: Bool) -> some View {
        Button {
            showChapters = false
            audio.playChapter(n)
            follow += 1
        } label: {
            Text("\(n)")
                .font(.system(size: 19, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(on ? Color.black : Color.white)
                .frame(width: 54, height: 54)
                .background(on ? Color.white : Color.clear, in: Circle())
                .contentShape(Circle())
                .glassEffect(.regular.interactive(), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Глава \(n)")
    }
}

/// Аудио: записи (ставятся в «Библиотеке модулей» → «Аудио») и книги, скачанные для прослушивания без интернета
struct AudioSettingsView: View {
    @EnvironmentObject private var store: ModuleStore
    @EnvironmentObject private var audio: AudioEngine
    @State private var packs: [AudioPack] = []
    @State private var loaded = false
    @State private var progress: [String: (Int, Int)] = [:]
    @State private var tasks: [String: Task<Void, Never>] = [:]
    @State private var refresh = 0
    @AppStorage("audioFollowsTranslation") private var follows = true

    var body: some View {
        List {
            Section {
                Toggle("Запись на языке перевода", isOn: $follows)
            } footer: {
                Text("Поменяли перевод во время чтения вслух — запись подбирается на его языке.")
            }
            if loaded && packs.isEmpty {
                Section {
                    Text("Записей пока нет. Установите их: «Ещё» → «Библиотека модулей» → «Аудио».")
                        .foregroundStyle(.secondary)
                }
            }
            ForEach(packs, id: \.id) { pack in
                Section {
                    ForEach(pack.books(), id: \.self) { book in
                        let key = "\(pack.id)|\(book)"
                        let offline = OfflineAudio.isBookOffline(pack, book)
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(Books.info(book)?.name ?? book)
                                if offline {
                                    Text("Скачано · \(ByteCountFormatter.string(fromByteCount: Int64(OfflineAudio.bytes(pack, book)), countStyle: .file))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if let p = progress[key] {
                                ProgressView(value: Double(p.0), total: Double(max(1, p.1)))
                                    .frame(width: 70)
                                Button { tasks[key]?.cancel() } label: { Image(systemName: "xmark.circle") }
                                    .buttonStyle(.plain)
                            } else if offline {
                                Button(role: .destructive) {
                                    OfflineAudio.remove(pack, book)
                                    refresh += 1
                                } label: { Image(systemName: "trash") }
                                .buttonStyle(.plain)
                            } else {
                                Button { download(pack, book, key) } label: { Image(systemName: "arrow.down.circle") }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                } header: {
                    Text(pack.title)
                }
            }
        }
        .id(refresh)
        .navigationTitle("Аудио")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            packs = await audio.allPacks(store)
            loaded = true
        }
    }

    private func download(_ pack: AudioPack, _ book: String, _ key: String) {
        progress[key] = (0, pack.urls(of: book).count)
        tasks[key] = Task {
            do {
                try await OfflineAudio.download(pack, book) { done, total in progress[key] = (done, total) }
            } catch {
                // остановили или нет сети — недокачанное остаётся и докачается в следующий раз
            }
            progress[key] = nil
            tasks[key] = nil
            refresh += 1
        }
    }
}

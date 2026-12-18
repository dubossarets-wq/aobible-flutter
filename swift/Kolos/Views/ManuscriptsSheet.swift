import SwiftUI

/// «Рукописи»: в каких древних рукописях есть стих (как ManuscriptsSheet.jsx в вебе и manuscripts.dart во Flutter).
/// У рукописи НЗ со снимком — снимок листа в приложении (ManuscriptViewer), у остальных — страница стиха на сайте владельца во встроенном браузере (InAppBrowser).
/// Данные — Core/Manuscripts.swift
struct ManuscriptsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let book: String
    let chapter: Int
    let verse: Int
    @State private var sinaiUp = true
    @State private var loaded: [Manuscript]?
    @State private var viewing: ViewerStart?
    struct ViewerStart: Identifiable { let id: String }

    private var title: String {
        let short = Books.info(book)?.short ?? book
        return "\(short) \(chapter):\(verse)"
    }

    var body: some View {
        let items = loaded ?? Manuscripts.list(book, chapter, verse)
        let all = Manuscripts.allURL(book, chapter, verse)
        NavigationStack {
            List {
                if items.isEmpty {
                    Text("Этого стиха нет в рукописях, снимки которых открыты.").foregroundStyle(.secondary)
                } else {
                    Section {
                        ForEach(items) { m in
                            let off = m.id == "01" && m.img == nil && !sinaiUp
                            row(sign: m.sign, name: m.name,
                                sub: off ? String(localized: "Сайт кодекса сейчас не отвечает") : "\(m.when), \(m.sub)",
                                url: m.url, off: off, image: m.img == nil ? nil : { viewing = ViewerStart(id: m.id) })
                        }
                    }
                }
                if let all {
                    Section {
                        row(sign: nil, name: String(localized: "Все рукописи с этим стихом"), sub: String(localized: "Список на сайте INTF, Мюнстер"), url: all, off: false, image: nil)
                    } footer: {
                        Text("Снимки показываются с сайтов библиотек, которые их хранят. Где место стиха удалось точно найти по расшифровке листа, оно отмечено на снимке жёлтым.")
                    }
                } else {
                    Section {} footer: {
                        Text("Снимки показываются с сайтов библиотек, которые их хранят. Где место стиха удалось точно найти по расшифровке листа, оно отмечено на снимке жёлтым.")
                    }
                }
            }
            .navigationTitle("Рукописи: \(title)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Готово") { dismiss() }
                }
            }
        }
        .task {
            let all = await Manuscripts.withImages(Manuscripts.list(book, chapter, verse))
            loaded = all
            if all.contains(where: { $0.id == "01" && $0.img == nil }) { sinaiUp = await Manuscripts.sinaiticusUp() }
            // одна рукопись со снимком — сразу снимок (Синайский-ссылку не считаем, если его сайт не отвечает)
            let usable = all.filter { $0.id != "01" || $0.img != nil || sinaiUp }
            if usable.count == 1, let m = usable.first, m.img != nil { viewing = ViewerStart(id: m.id) }
        }
        .sheet(item: $viewing) { v in
            ManuscriptViewer(items: (loaded ?? []).filter { $0.img != nil }, ref: title, current: v.id)
        }
        .presentationDetents([.medium, .large])
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    private func row(sign: String?, name: String, sub: String, url: URL, off: Bool, image: (() -> Void)?) -> some View {
        Button { if let image { image() } else { InAppBrowser.open(url) } } label: {
            HStack(spacing: 12) {
                if let sign {
                    Text(verbatim: sign)
                        .font(.footnote.weight(.bold))
                        .frame(minWidth: 44)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 6))
                        .opacity(off ? 0.55 : 1)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: name).font(.body.weight(sign == nil ? .regular : .semibold)).opacity(off ? 0.55 : 1)
                    Text(verbatim: sub).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: image == nil ? "arrow.up.right.square" : "photo").foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .contentShape(Rectangle())
        }
    }
}

/// Снимки листов рукописей со стихом: листание между рукописями, увеличение, место стиха — еле заметным жёлтым
/// (кнопка-маркер скрывает и показывает его, выбор запоминается — как на сайте и во Flutter)
struct ManuscriptViewer: View {
    @Environment(\.dismiss) private var dismiss
    let items: [Manuscript]
    let ref: String
    @State var current: String
    @AppStorage("ivMarks") private var showMarks = true

    var body: some View {
        let shown = items.first { $0.id == current } ?? items.first
        NavigationStack {
            TabView(selection: $current) {
                ForEach(items) { m in
                    page(m).tag(m.id)
                }
            }
            .tabViewStyle(.page)
            .navigationTitle(String(localized: "Рукописи: \(ref)"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if shown?.mark != nil {
                    ToolbarItem(placement: .topBarLeading) { markerButton }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Готово") { dismiss() } }
            }
        }
        .presentationDetents([.large])
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    private var markerButton: some View {
        Button { showMarks.toggle() } label: {
            Image(systemName: "highlighter")
                .foregroundStyle(showMarks ? Color.orange : Color.secondary)
                .padding(6)
                .background(showMarks ? Color.yellow.opacity(0.3) : Color.clear, in: Circle())
        }
        .accessibilityLabel(showMarks ? String(localized: "Скрыть отметку стиха") : String(localized: "Показать отметку стиха"))
    }

    private func note(_ m: Manuscript) -> String {
        if let n = m.note { return n }
        return m.mark != nil ? String(localized: "\(ref) — отмечено жёлтым на снимке") : String(localized: "\(ref) — на этом листе; место стиха на снимке не отмечено")
    }

    private func page(_ m: Manuscript) -> some View {
        let title = [m.name, Manuscripts.folioLabel(m.folio)].filter { !$0.isEmpty }.joined(separator: ", ")
        return VStack(spacing: 8) {
            ZoomableImage(url: m.img, marks: showMarks ? m.mark : nil)
                .frame(maxHeight: .infinity)
            Text(verbatim: title).font(.headline).multilineTextAlignment(.center)
            Text(verbatim: note(m)).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Text(verbatim: "\(m.when), \(m.credit)").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("на сайте библиотеки") { InAppBrowser.open(m.url) }.font(.footnote)
        }
        .padding()
    }
}

// MARK: - Раздел «Рукописи» в «Ещё»: книги → главы → листы (как на сайте и во Flutter)

struct ManuscriptsBrowser: View {
    @State private var tab = "OT"
    @State private var sinaiUp = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Picker("", selection: $tab) {
                    Text("Ветхий Завет").tag("OT")
                    Text("Новый Завет").tag("NT")
                }
                .pickerStyle(.segmented)
                Text("Выберите книгу и главу — откроются снимки листов древних рукописей. Бледные книги и главы — без рукописей.")
                    .font(.subheadline).foregroundStyle(.secondary)
                ForEach(bookCategories.filter { cat in cat.ids.contains { Books.info($0)?.t == tab } }, id: \.title) { cat in
                    let ids = cat.ids.filter { Books.info($0)?.t == tab }
                    HStack(spacing: 8) {
                        Circle().fill(cat.color).frame(width: 7, height: 7)
                        Text(LocalizedStringKey(cat.title)).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                        ForEach(ids, id: \.self) { id in bookCell(id) }
                    }
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle("Рукописи")
        .navigationBarTitleDisplayMode(.inline)
        .task { sinaiUp = await Manuscripts.sinaiticusUp() }
    }

    private func bookCell(_ id: String) -> some View {
        let on = Manuscripts.bookHas(id, sinaiUp: sinaiUp)
        let b = Books.info(id)
        return NavigationLink {
            ManuscriptChapters(book: id, sinaiUp: sinaiUp)
        } label: {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: (b?.short ?? id).replacingOccurrences(of: ".", with: "")).font(.headline)
                Text(verbatim: b?.name ?? id).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            .foregroundStyle(.primary)
        }
        .disabled(!on)
        .opacity(on ? 1 : 0.35)
    }
}

private struct ManuscriptChapters: View {
    let book: String
    let sinaiUp: Bool

    var body: some View {
        let n = Versification.synodalVerses(book).count
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 8)], spacing: 8) {
                ForEach(Array(stride(from: 1, through: max(1, n), by: 1)), id: \.self) { c in
                    let on = Manuscripts.chapterHas(book, c, sinaiUp: sinaiUp)
                    NavigationLink {
                        ManuscriptChapterView(book: book, chapter: c, sinaiUp: sinaiUp)
                    } label: {
                        Text(verbatim: "\(c)").font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                            .foregroundStyle(.primary)
                    }
                    .disabled(!on)
                    .opacity(on ? 1 : 0.35)
                }
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
        .navigationTitle(Books.info(book)?.name ?? book)
        .navigationSubtitle(String(localized: "Рукописи"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ManuscriptChapterView: View {
    let book: String
    let chapter: Int
    let sinaiUp: Bool
    @State private var list: [ChapterManuscript]?
    @State private var viewing: ChapterManuscript?

    private var title: String { "\(Books.info(book)?.name ?? book) \(chapter)" }

    var body: some View {
        List {
            if let list {
                Section {
                    ForEach(list) { x in
                        Button {
                            if x.leaves.isEmpty { InAppBrowser.open(x.m.url) } else { viewing = x }
                        } label: {
                            HStack(spacing: 12) {
                                Text(verbatim: x.m.sign)
                                    .font(.footnote.weight(.bold))
                                    .frame(minWidth: 44)
                                    .padding(.horizontal, 6).padding(.vertical, 3)
                                    .background(Color.accentColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 6))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(verbatim: x.m.name).font(.body.weight(.semibold))
                                    Text(verbatim: line(x)).font(.footnote).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: x.leaves.isEmpty ? "arrow.up.right.square" : "photo").foregroundStyle(.secondary)
                            }
                            .foregroundStyle(.primary)
                            .contentShape(Rectangle())
                        }
                    }
                } footer: {
                    Text("Снимки показываются с сайтов библиотек, которые их хранят. Где место стиха удалось точно найти по расшифровке листа, оно отмечено на снимке жёлтым.")
                }
            } else {
                HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, 24).listRowBackground(Color.clear)
            }
        }
        .navigationTitle(title)
        .navigationSubtitle(String(localized: "Рукописи"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            let all = await Manuscripts.chapter(book, chapter).filter { $0.m.id != "01" || !$0.leaves.isEmpty || sinaiUp }
            list = all
            if all.count == 1, let one = all.first, !one.leaves.isEmpty { viewing = one }
        }
        .sheet(item: $viewing) { x in
            ManuscriptViewer(items: x.leaves, ref: "\(Books.info(book)?.short ?? book) \(chapter)", current: x.leaves.first?.id ?? "")
        }
    }

    private func line(_ x: ChapterManuscript) -> String {
        var parts = [x.m.when, x.m.sub].filter { !$0.isEmpty }
        if !x.leaves.isEmpty { parts.append(String(localized: "листов: \(x.leaves.count)")) }
        return parts.joined(separator: ", ")
    }
}

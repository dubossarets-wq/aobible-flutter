import SwiftUI

/// «Рукописи»: в каких древних рукописях есть стих (как ManuscriptsSheet.jsx в вебе и manuscripts.dart во Flutter).
/// У рукописи НЗ со снимком — снимок листа в приложении (ManuscriptViewer), у остальных — страница стиха на сайте
/// владельца. Данные — Core/Manuscripts.swift
struct ManuscriptsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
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
            loaded = await Manuscripts.withImages(Manuscripts.list(book, chapter, verse))
            if items.contains(where: { $0.id == "01" && $0.doc == nil }) { sinaiUp = await Manuscripts.sinaiticusUp() }
        }
        .sheet(item: $viewing) { v in
            ManuscriptViewer(items: (loaded ?? []).filter { $0.img != nil }, ref: title, current: v.id)
        }
        .presentationDetents([.medium, .large])
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    private func row(sign: String?, name: String, sub: String, url: URL, off: Bool, image: (() -> Void)?) -> some View {
        Button { if let image { image() } else { openURL(url) } } label: {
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
    @Environment(\.openURL) private var openURL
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
        m.mark != nil ? String(localized: "\(ref) — отмечено жёлтым на снимке") : String(localized: "\(ref) — на этом листе; место стиха на снимке не отмечено")
    }

    private func page(_ m: Manuscript) -> some View {
        let title = [m.name, Manuscripts.folioLabel(m.folio)].filter { !$0.isEmpty }.joined(separator: ", ")
        return VStack(spacing: 8) {
            ZoomableImage(url: m.img, marks: showMarks ? m.mark : nil)
                .frame(maxHeight: .infinity)
            Text(verbatim: title).font(.headline).multilineTextAlignment(.center)
            Text(verbatim: note(m)).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Text(verbatim: "\(m.when), \(m.credit)").font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("на сайте библиотеки") { openURL(m.url) }.font(.footnote)
        }
        .padding()
    }
}

import SwiftUI

/// «Рукописи»: в каких древних рукописях есть стих; нажатие открывает страницу этого стиха на сайте владельца снимков
/// (как ManuscriptsSheet.jsx в вебе и manuscripts.dart во Flutter). Данные — Core/Manuscripts.swift
struct ManuscriptsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let book: String
    let chapter: Int
    let verse: Int
    @State private var sinaiUp = true

    private var title: String {
        let short = Books.info(book)?.short ?? book
        return "\(short) \(chapter):\(verse)"
    }

    var body: some View {
        let items = Manuscripts.list(book, chapter, verse)
        let all = Manuscripts.allURL(book, chapter, verse)
        NavigationStack {
            List {
                if items.isEmpty {
                    Text("Этого стиха нет в рукописях, снимки которых открыты.").foregroundStyle(.secondary)
                } else {
                    Section {
                        ForEach(items) { m in
                            row(sign: m.sign, name: m.name,
                                sub: m.id == "01" && !sinaiUp ? String(localized: "Сайт кодекса сейчас не отвечает") : "\(m.when), \(m.sub)",
                                url: m.url, off: m.id == "01" && !sinaiUp)
                        }
                    }
                }
                if let all {
                    Section {
                        row(sign: nil, name: String(localized: "Все рукописи с этим стихом"), sub: String(localized: "Список на сайте INTF, Мюнстер"), url: all, off: false)
                    } footer: {
                        Text("Снимки хранят библиотеки: приложение открывает нужную страницу на их сайте.")
                    }
                } else {
                    Section {} footer: {
                        Text("Снимки хранят библиотеки: приложение открывает нужную страницу на их сайте.")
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
            if items.contains(where: { $0.id == "01" }) { sinaiUp = await Manuscripts.sinaiticusUp() }
        }
        .presentationDetents([.medium, .large])
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }

    private func row(sign: String?, name: String, sub: String, url: URL, off: Bool) -> some View {
        Button { openURL(url) } label: {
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
                Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary)
            }
            .foregroundStyle(.primary)
            .contentShape(Rectangle())
        }
    }
}

import SwiftUI

/// «Ещё»: сгруппированный список с крупным заголовком — шапка, сворачивание заголовка, края прокрутки и стекло
/// рисует сама система
struct MoreView: View {
    @EnvironmentObject private var marks: MarksStore
    @AppStorage(TabFunction.leftKey) private var tabLeft = TabFunction.plans.rawValue
    @AppStorage(TabFunction.rightKey) private var tabRight = TabFunction.saved.rawValue
    @State private var bookmarkedMessage: String?
    @EnvironmentObject private var store: ModuleStore
    @EnvironmentObject private var panes: PanesStore
    @EnvironmentObject private var audio: AudioEngine
    @Environment(\.openVerse) private var openVerse

    var body: some View {
        NavigationStack {
            List {
                // аккаунт — в самом верху: вход и синхронизация данных между устройствами
                Section {
                    NavigationLink { AccountView() } label: { AccountRow() }
                }
                // настройки, вынесенные сюда из «Настроек» и «Оформления»
                QuickSettingsSection()
                // «Планы» и «Закладки», убранные из нижнего меню, — здесь
                let inBar = Set([tabLeft, tabRight])
                if !inBar.contains(TabFunction.plans.rawValue) || !inBar.contains(TabFunction.saved.rawValue) {
                    Section {
                        if !inBar.contains(TabFunction.plans.rawValue) {
                            NavigationLink { TabFunction.plans.page } label: {
                                IconLabel(title: "Планы", symbol: "calendar", color: .orange)
                            }
                        }
                        if !inBar.contains(TabFunction.saved.rawValue) {
                            NavigationLink { TabFunction.saved.page } label: {
                                IconLabel(title: "Закладки", symbol: "heart.fill", color: .red)
                            }
                        }
                    }
                }
                Section {
                    NavigationLink {
                        HistoryView()
                    } label: {
                        IconLabel(title: "История", symbol: "clock.arrow.circlepath", color: .blue)
                    }
                }
                Section {
                    Button {
                        if let p = panes.panes.first, let here = panes.livePlace(p.id) {
                            // закладка на текущее место (верхний видимый стих): повторное нажатие снимает её
                            let v = max(1, here.verse)
                            marks.toggleBookmark(p.book, p.chapter, v, text: String((store.verseText(module: p.moduleId, book: p.book, chapter: p.chapter, verse: v) ?? "").prefix(160)))
                            let name = Books.info(p.book)?.name ?? p.book
                            bookmarkedMessage = marks.isBookmarked(p.book, p.chapter, v)
                                ? "Закладка поставлена: \(name) \(p.chapter):\(v)"
                                : "Закладка снята: \(name) \(p.chapter):\(v)"
                        }
                    } label: {
                        IconLabel(title: "Закладка на это место", symbol: "bookmark.fill", color: .orange)
                    }
                    .buttonStyle(.plain)
                    NavigationLink {
                        SermonsView()
                    } label: {
                        IconLabel(title: "Проповеди", symbol: "doc.text.fill", color: Color(red: 0.35, green: 0.34, blue: 0.84))
                    }
                    Button {
                        if let p = panes.panes.first {
                            openVerse(p.book, p.chapter, max(1, p.verse))
                            Task { await audio.listen(store: store, moduleId: p.moduleId, from: Place(book: p.book, chapter: p.chapter, verse: max(1, p.verse))) }
                        }
                    } label: {
                        IconLabel(title: "Слушать с этого места", symbol: "headphones", color: Color(red: 1.0, green: 0.18, blue: 0.33))
                    }
                    .buttonStyle(.plain)
                    NavigationLink {
                        MapsView()
                    } label: {
                        IconLabel(title: "Карты", symbol: "map.fill", color: .green)
                    }
                }
                // изучение Писания: темы, слова, словарь и древние рукописи — одним разделом
                Section {
                    NavigationLink {
                        GuideView()
                    } label: {
                        IconLabel(title: "Путеводитель", symbol: "signpost.right.fill", color: .orange)
                    }
                    NavigationLink {
                        SymphonyView()
                    } label: {
                        IconLabel(title: "Симфония", symbol: "text.magnifyingglass", color: .indigo)
                    }
                    NavigationLink {
                        DictionaryView()
                    } label: {
                        IconLabel(title: "Словарь", symbol: "character.book.closed.fill", color: .green)
                    }
                    NavigationLink {
                        ManuscriptsBrowser()
                    } label: {
                        IconLabel(title: "Рукописи", symbol: "scroll.fill", color: .brown)
                    }
                }
                Section {
                    NavigationLink {
                        LibraryScreen()
                    } label: {
                        IconLabel(title: "Библиотека модулей", symbol: "books.vertical.fill", color: .teal)
                    }
                    NavigationLink {
                        AudioSettingsView()
                    } label: {
                        IconLabel(title: "Аудио", symbol: "waveform", color: Color(red: 1.0, green: 0.18, blue: 0.33))
                    }
                }
                Section {
                    NavigationLink {
                        AppearanceView()
                    } label: {
                        IconLabel(title: "Оформление", symbol: "paintbrush.fill", color: .purple)
                    }
                    NavigationLink {
                        AppIconView()
                    } label: {
                        IconLabel(title: "Значок приложения", symbol: "app.badge.fill", color: .blue)
                    }
                    NavigationLink {
                        SelBarSettingsView()
                    } label: {
                        IconLabel(title: "Кнопки выделения", symbol: "rectangle.and.hand.point.up.left.fill", color: .indigo)
                    }
                    NavigationLink {
                        SettingsView()
                    } label: {
                        IconLabel(title: "Настройки", symbol: "gearshape.fill", color: .gray)
                    }
                    NavigationLink {
                        MyDataView()
                    } label: {
                        IconLabel(title: "Мои данные", symbol: "externaldrive.fill", color: .gray)
                    }
                    NavigationLink {
                        HelpView()
                    } label: {
                        IconLabel(title: "Инструкция", symbol: "book.fill", color: .blue)
                    }
                    NavigationLink {
                        ReportView()
                    } label: {
                        IconLabel(title: "Сообщить о проблеме", symbol: "exclamationmark.bubble.fill", color: .red)
                    }
                    NavigationLink {
                        NewsView()
                    } label: {
                        IconLabel(title: "Что нового", symbol: "sparkles", color: .orange)
                    }
                    NavigationLink {
                        AboutView()
                    } label: {
                        IconLabel(title: "О приложении", symbol: "info.circle.fill", color: .gray)
                    }
                }
            }
            .navigationTitle("Ещё")
            .alert("Закладка", isPresented: Binding(get: { bookmarkedMessage != nil }, set: { if !$0 { bookmarkedMessage = nil } })) {
                Button("OK") {}
            } message: {
                Text(bookmarkedMessage ?? "")
            }
        }
    }

    private struct LibraryScreen: View {
        @EnvironmentObject private var panes: PanesStore

        var body: some View {
            ModulesList(selected: panes.primaryBinding())
                .navigationTitle("Библиотека модулей")
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    private func link(_ title: String, _ symbol: String, _ color: Color) -> some View {
        NavigationLink {
            SoonView(title: title, symbol: symbol)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
        } label: {
            IconLabel(title: LocalizedStringKey(title), symbol: symbol, color: color)
        }
    }
}

import SwiftUI

/// «Кнопки выделения»: какие действия стоят на панели под выделенными стихами и в каком порядке.
/// Порядок — перетаскиванием за ручку справа; «−» убирает кнопку в меню «⋯», «+» ставит на панель (до пяти).
struct SelBarSettingsView: View {
    @AppStorage(SelAction.storageKey) private var raw = ""

    private var bar: [SelAction] { SelAction.parse(raw) }
    private var rest: [SelAction] { SelAction.allCases.filter { !bar.contains($0) } }
    private var full: Bool { bar.count >= SelAction.maxOnBar }

    var body: some View {
        List {
            Section {
                if bar.isEmpty {
                    Text("Все действия — в меню «⋯»").foregroundStyle(.secondary)
                }
                ForEach(bar) { a in
                    HStack(spacing: 12) {
                        Button { save(bar.filter { $0 != a }) } label: {
                            Image(systemName: "minus.circle.fill").font(.title3).foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Убрать с панели")
                        Label(LocalizedStringKey(a.title), systemImage: a.icon)
                    }
                }
                .onMove { from, to in
                    var b = bar
                    b.move(fromOffsets: from, toOffset: to)
                    save(b)
                }
            } header: {
                Text("На панели")
            } footer: {
                Text("Перетащите, чтобы изменить порядок. На панели — до пяти кнопок. «Часть стиха», «Всё о стихе» и некоторые другие видны, только когда выделен один стих.")
            }
            Section {
                ForEach(rest) { a in
                    HStack(spacing: 12) {
                        Button { save(bar + [a]) } label: {
                            Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(full ? Color.secondary : Color.green)
                        }
                        .buttonStyle(.plain)
                        .disabled(full)
                        .accessibilityLabel("Добавить на панель")
                        Label(LocalizedStringKey(a.title), systemImage: a.icon)
                    }
                }
            } header: {
                Text("В меню «⋯»")
            }
            Section {
                Button("Как было") { raw = "" }
                    .disabled(raw.isEmpty)
            }
        }
        // ручки перетаскивания видны сразу, без кнопки «Изменить»
        .environment(\.editMode, .constant(.active))
        .navigationTitle("Кнопки выделения")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func save(_ list: [SelAction]) {
        raw = SelAction.join(list)
    }
}

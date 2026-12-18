import SwiftUI

/// Значок приложения на выбор: новый (основной), прежний и варианты без цвета и без градиента.
/// Значки — Assets.xcassets/AppIcon*.appiconset, картинки для выбора — Preview*.imageset (tool/icons/gen_icons.py);
/// имена других значков перечислены в project.yml (ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES)
struct AppIconView: View {
    /// nil — основной значок
    private static let icons: [(name: String?, asset: String, title: LocalizedStringKey)] = [
        (nil, "AppIcon", "Новый"),
        ("AppIconClassic", "AppIconClassic", "Прежний"),
        ("AppIconGraphite", "AppIconGraphite", "Графит"),
        ("AppIconBlue", "AppIconBlue", "Синий"),
        ("AppIconGraphiteSolid", "AppIconGraphiteSolid", "Графит без градиента"),
        ("AppIconLight", "AppIconLight", "Светлый"),
        ("AppIconLightGraphite", "AppIconLightGraphite", "Светлый графит"),
    ]

    @State private var current: String? = UIApplication.shared.alternateIconName
    @State private var failure: String?
    private let columns = [GridItem(.adaptive(minimum: 104), spacing: 12)]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(Self.icons, id: \.asset) { icon in
                    let on = current == icon.name
                    Button { choose(icon.name) } label: {
                        VStack(spacing: 9) {
                            Image("Preview\(icon.asset)")
                                .resizable()
                                .frame(width: 64, height: 64)
                                .shadow(color: .black.opacity(0.16), radius: 6, y: 3)
                            Text(icon.title)
                                .font(.footnote.weight(on ? .semibold : .regular))
                                .foregroundStyle(on ? .primary : .secondary)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .padding(.horizontal, 6)
                        // выбранный — плашкой акцента, без галочки
                        .background(on ? Color.accentColor.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(on ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: on ? 1.5 : 1))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            if let failure {
                Text(failure).font(.footnote).foregroundStyle(.red).padding(.horizontal, 16)
            }
        }
        .navigationTitle("Значок приложения")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choose(_ name: String?) {
        guard UIApplication.shared.supportsAlternateIcons, name != current else { return }
        Task {
            do {
                try await UIApplication.shared.setAlternateIconName(name)
                current = name
                failure = nil
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

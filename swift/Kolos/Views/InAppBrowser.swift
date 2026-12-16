import SafariServices
import SwiftUI

/// Сайт внутри приложения (SFSafariViewController поверх текущего экрана), а не переход в Safari:
/// рукописи, сайты библиотек. Показывается поверх самого верхнего листа, поэтому работает и из вложенных листов
enum InAppBrowser {
    @MainActor static func open(_ url: URL) {
        guard url.scheme == "https" || url.scheme == "http" else { UIApplication.shared.open(url); return }
        let root = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        var top = root
        while let next = top?.presentedViewController { top = next }
        let vc = SFSafariViewController(url: url)
        vc.dismissButtonStyle = .done
        vc.modalPresentationStyle = .pageSheet
        top?.present(vc, animated: true)
    }
}

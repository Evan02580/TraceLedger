import UIKit

enum HomeAction {
    case home, addExpense

    init?(shortcut: UIApplicationShortcutItem) {
        guard let bundle = Bundle.main.bundleIdentifier, shortcut.type == bundle + ".addExpense" else { return nil }
        self = .addExpense
    }
}

@MainActor
final class QuickActionDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication, configurationForConnecting session: UISceneSession,
        options: UIScene.ConnectionOptions
    ) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = QuickActionSceneDelegate.self
        // Cold launch delivers the shortcut only in the connection options.
        if let shortcut = options.shortcutItem, let action = HomeAction(shortcut: shortcut) {
            AppState.shared.receiveHomeAction(action)
        }
        return configuration
    }
}

@MainActor
final class QuickActionSceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(
        _ windowScene: UIWindowScene, performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        guard let action = HomeAction(shortcut: shortcutItem) else { return completionHandler(false) }
        AppState.shared.receiveHomeAction(action)
        completionHandler(true)
    }
}

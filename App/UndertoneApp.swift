import SwiftUI
import UIKit
import UndertoneCore

@main
struct UndertoneApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var app = AppModel.shared
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            Root()
                .environment(app)
                .onOpenURL { url in
                    if url.isFileURL { app.importFile(url) }
                    else if url.host() == "capture" { app.showCapture = true }
                }
        }
        .onChange(of: phase) { _, p in if p == .background { app.enterBackground() } }
    }
}

private struct Root: View {
    @Environment(AppModel.self) private var app
    var body: some View {
        Group { if app.settings.onboarded { HomeView() } else { OnboardingView() } }
            .themed()
            .alert("Undertone", isPresented: Binding(get: { app.message != nil }, set: { if !$0 { app.message = nil } })) { Button("OK") {} } message: { Text(app.message ?? "") }
    }
}

/// Handles the quick actions on the app icon.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        if let item = options.shortcutItem { AppDelegate.handle(item) }
        let c = UISceneConfiguration(name: nil, sessionRole: session.role)
        c.delegateClass = SceneDelegate.self
        return c
    }

    @MainActor static func handle(_ item: UIApplicationShortcutItem) {
        switch item.type {
        case "capture": AppModel.shared.showCapture = true
        case "new": AppModel.shared.showNewStory = true
        default: break
        }
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func windowScene(_ scene: UIWindowScene, performActionFor item: UIApplicationShortcutItem, completionHandler: @escaping (Bool) -> Void) {
        AppDelegate.handle(item)
        completionHandler(true)
    }
}

import SwiftUI

@main
struct edidomApp: App {
    // The app delegate owns the backend so `applicationWillTerminate` can shut
    // it down synchronously (a deferred/async hook lets the app exit first,
    // orphaning the process).
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(appDelegate.backend)
                .frame(minWidth: 1000, minHeight: 680)
                .task {
                    await appDelegate.backend.start()
                    if appDelegate.backend.isConnected { await app.loadInitial() }
                }
                .onChange(of: appDelegate.backend.isConnected) { _, connected in
                    if connected { Task { await app.loadInitial() } }
                }
        }
        .defaultSize(width: 1240, height: 820)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let backend = BackendManager()

    func applicationWillTerminate(_ notification: Notification) {
        // Synchronous — runs before the process exits, so the backend we
        // spawned is terminated instead of being reparented to launchd.
        backend.stop()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

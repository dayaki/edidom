import SwiftUI

@main
struct edidomApp: App {
    @StateObject private var app = AppState()
    @StateObject private var settings = SettingsStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .environmentObject(settings)
                .frame(minWidth: 1000, minHeight: 680)
        }
        .defaultSize(width: 1240, height: 820)

        Settings {
            SettingsView().environmentObject(settings)
        }
    }
}

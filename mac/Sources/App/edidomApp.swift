import SwiftUI

@main
struct edidomApp: App {
    @StateObject private var app = AppState()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(app)
                .frame(minWidth: 1000, minHeight: 680)
        }
        .defaultSize(width: 1240, height: 820)
    }
}

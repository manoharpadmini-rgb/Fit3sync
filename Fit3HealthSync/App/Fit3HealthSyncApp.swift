import SwiftUI

@main
struct Fit3HealthSyncApp: App {
    @State private var appState = AppState()

    var body: some Scene {
        WindowGroup {
            MainTabView(appState: appState)
        }
    }
}

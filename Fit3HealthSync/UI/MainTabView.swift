import SwiftUI

public struct MainTabView: View {
    @Bindable public var appState: AppState
    @State private var selectedTab: AppTab = .dashboard

    public enum AppTab: Hashable {
        case dashboard
        case device
        case sync
    }

    public init(appState: AppState) {
        self.appState = appState
    }

    public var body: some View {
        TabView(selection: $selectedTab) {
            DashboardView(appState: appState) {
                selectedTab = .device
            }
            .tabItem {
                Label("Today", systemImage: "heart.text.square.fill")
            }
            .tag(AppTab.dashboard)

            DeviceScannerView(appState: appState)
                .tabItem {
                    Label("Fit3 & GATT", systemImage: "applewatch.radiowaves.left.and.right")
                }
                .tag(AppTab.device)

            HealthSyncView(appState: appState)
                .tabItem {
                    Label("Health Sync", systemImage: "arrow.triangle.2.circlepath.circle.fill")
                }
                .tag(AppTab.sync)
        }
        .tint(SamsungHealthTheme.emerald)
    }
}

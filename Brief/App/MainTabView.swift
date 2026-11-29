//
//  MainTabView.swift
//  Brief
//
//  Root two-tab navigation shell with connectivity banner inset.
//

import SwiftUI

enum AppTab: Hashable {
    case discover
    case saved
}

struct MainTabView: View {
    @Environment(AppEnvironment.self) private var environment
    @State private var selectedTab: AppTab = .discover

    var body: some View {
        TabView(selection: $selectedTab) {
            FeedTabView(viewModel: environment.feedViewModel)
                .tabItem {
                    Label("Discover", systemImage: "newspaper")
                }
                .tag(AppTab.discover)

            SavedTabView(viewModel: environment.savedViewModel)
                .tabItem {
                    Label("Saved", systemImage: "bookmark.fill")
                }
                .tag(AppTab.saved)
        }
        .tint(AppTheme.brand)
        .safeAreaInset(edge: .top, spacing: 0) {
            OfflineBannerView(status: environment.networkMonitor.currentStatus)
        }
        .animation(AppMotion.snappy, value: environment.networkMonitor.currentStatus)
    }
}

#Preview {
    MainTabView()
        .environment(
            AppEnvironment(
                networkMonitor: NetworkMonitor(startMonitoring: false),
                inMemoryPersistence: true,
                startBackgroundSync: false
            )
        )
}

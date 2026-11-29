import SwiftUI

@main
struct TamrinWatchApp: App {
    @State private var app = WatchAppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(app)
                .environment(app.settings)
                .environment(\.locale, app.settings.locale)
                .environment(\.layoutDirection, app.settings.isRTL ? .rightToLeft : .leftToRight)
                .tint(WatchTheme.accent)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { app.activeWorkout?.ensureHealthSession() }
        }
    }
}

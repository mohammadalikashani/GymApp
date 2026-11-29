import SwiftUI
import GymDomain

@main
struct GymCompanionApp: App {
    @State private var app = AppModel.live()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(app)
                .environment(app.settings)
                .environment(\.locale, app.settings.locale)
                .environment(\.layoutDirection, app.settings.isRTL ? .rightToLeft : .leftToRight)
                .preferredColorScheme(app.settings.appearance.colorScheme)
                .tint(Theme.accent)
        }
    }
}

extension AppearanceMode {
    var colorScheme: ColorScheme? {
        switch self {
        case .dark: .dark
        case .light: .light
        case .system: nil
        }
    }
}

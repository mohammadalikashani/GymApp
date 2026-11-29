import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var s

    var body: some View {
        @Bindable var app = app
        TabView {
            Tab(s.t("Today"), systemImage: "bolt.heart") { TodayView() }
            Tab(s.t("Plans"), systemImage: "list.clipboard") { PlansView() }
            Tab(s.t("Library"), systemImage: "figure.strengthtraining.traditional") { LibraryView() }
            Tab(s.t("History"), systemImage: "calendar") { HistoryView() }
            Tab(s.t("Settings"), systemImage: "gearshape") { SettingsView() }
        }
        .modifier(ResumeAccessoryModifier(workout: app.isWorkoutPresented ? nil : app.activeWorkout))
        .fullScreenCover(isPresented: $app.isWorkoutPresented) {
            if let workout = app.activeWorkout {
                ActiveWorkoutView(model: workout)
                    .environment(app)
                    .environment(s)
                    .environment(\.locale, s.locale)
                    .environment(\.layoutDirection, s.isRTL ? .rightToLeft : .leftToRight)
            }
        }
        .alert(s.t("Something went wrong"), isPresented: Binding(get: { app.lastError != nil }, set: { if !$0 { app.lastError = nil } })) {
        } message: { Text(verbatim: app.lastError ?? "") }
    }
}

/// Attaches the mini player only while a minimised workout exists (an empty accessory would still draw a bar).
struct ResumeAccessoryModifier: ViewModifier {
    let workout: ActiveWorkoutModel?
    func body(content: Content) -> some View {
        if let workout {
            content.tabViewBottomAccessory { ResumeAccessory(model: workout) }
        } else {
            content
        }
    }
}

/// Mini player shown above the tab bar while a workout is minimised.
struct ResumeAccessory: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var s
    let model: ActiveWorkoutModel

    var body: some View {
        Button { app.isWorkoutPresented = true } label: {
            HStack {
                Image(systemName: "figure.strengthtraining.traditional").foregroundStyle(Theme.accent)
                Text(verbatim: model.session.daySnapshot.name).lineLimit(1)
                Spacer()
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    if let rest = model.state.currentRest(now: model.now) {
                        Text(verbatim: s.calendar.duration(rest.remainingSeconds.rounded(.up))).foregroundStyle(Theme.rest)
                    } else {
                        Text(verbatim: s.calendar.duration(model.state.totalSeconds(now: model.now)))
                    }
                }
                .monospacedDigit()
            }
            .padding(.horizontal, 16)
        }
        .buttonStyle(.plain)
    }
}

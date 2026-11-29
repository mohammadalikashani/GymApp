import SwiftUI
import GymDomain

struct SettingsView: View {
    @Environment(AppSettings.self) private var s
    @Environment(AppModel.self) private var app
    @State private var confirmDeleteAll = false
    @State private var deletedMessage: String?

    var body: some View {
        @Bindable var s = s
        NavigationStack {
            Form {
                Section(s.t("General")) {
                    Picker(s.t("Language"), selection: $s.language.onSet { app.watch?.scheduleBundle() }) {
                        Text(verbatim: "فارسی").tag(AppLanguage.persian)
                        Text(verbatim: "English").tag(AppLanguage.english)
                    }
                    Picker(s.t("Appearance"), selection: $s.appearance) {
                        Text(verbatim: s.t("Dark")).tag(AppearanceMode.dark)
                        Text(verbatim: s.t("Light")).tag(AppearanceMode.light)
                        Text(verbatim: s.t("System")).tag(AppearanceMode.system)
                    }
                }
                Section {
                    Toggle(s.t("Start rest automatically after a set"), isOn: $s.autoStartRest)
                    Picker(s.t("When the plan gives a range"), selection: $s.restRangePolicy) {
                        Text(verbatim: s.t("Use the maximum")).tag(RestRangePolicy.maximum)
                        Text(verbatim: s.t("Use the midpoint")).tag(RestRangePolicy.midpoint)
                        Text(verbatim: s.t("Use the minimum")).tag(RestRangePolicy.minimum)
                    }
                    Stepper(value: $s.fallbackRestSeconds, in: 15...300, step: 15) {
                        Text(verbatim: s.t("Default rest: %@", s.seconds(s.fallbackRestSeconds)))
                    }
                    Toggle(s.t("Notify when rest ends"), isOn: $s.restEndNotifications)
                    Toggle(s.t("Ring when rest ends (3-2-1 beeps)"), isOn: $s.restSound)
                } header: {
                    Text(verbatim: s.t("Rest timer"))
                } footer: {
                    Text(verbatim: s.t("Default rest is used only when the plan does not specify one."))
                }
                Section {
                    LabeledContent(s.t("Status")) {
                        Text(verbatim: app.watch?.isWatchAppInstalled == true
                             ? (app.watch?.lastSentAt.map { s.t("Plan sent %@", s.calendar.time($0)) } ?? s.t("Connected"))
                             : s.t("Watch app not installed"))
                    }
                    Toggle(s.t("Save watch workouts to Apple Health"), isOn: $s.saveWorkoutsToHealth)
                        .onChange(of: s.saveWorkoutsToHealth) { app.watch?.scheduleBundle() }
                    Button(s.t("Send plan to watch again")) { app.watch?.sendBundle(force: true) }
                } header: {
                    Text(verbatim: "Apple Watch")
                }
                Section(s.t("Suggestions")) {
                    Toggle(s.t("Show weight suggestions"), isOn: $s.showSuggestions)
                }
                Section {
                    Button(s.t("Delete all workout history"), role: .destructive) { confirmDeleteAll = true }
                } header: {
                    Text(verbatim: s.t("Data"))
                } footer: {
                    Text(verbatim: s.t("Plans and exercises are kept. A workout in progress is kept."))
                }
                Section {
                    Label(s.t("Everything works offline. Nothing leaves this phone."), systemImage: "lock.shield")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle(s.t("Settings"))
            .confirmationDialog(s.t("Delete all workout history?"), isPresented: $confirmDeleteAll, titleVisibility: .visible) {
                Button(s.t("Delete all"), role: .destructive) {
                    let n = app.deleteAllHistory()
                    deletedMessage = s.t("%@ workouts deleted", s.num(n))
                }
            } message: { Text(verbatim: s.t("This cannot be undone.")) }
            .alert(deletedMessage ?? "", isPresented: Binding(get: { deletedMessage != nil }, set: { if !$0 { deletedMessage = nil } })) {}
        }
    }
}

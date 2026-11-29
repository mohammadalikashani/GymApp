import SwiftUI
import GymDomain
import GymCore

struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var s
    @State private var query = ""
    @State private var exercises: [Exercise] = []
    @State private var creating = false

    var body: some View {
        NavigationStack {
            List(exercises) { ex in
                NavigationLink { ExerciseDetailView(exerciseID: ex.id) } label: { ExerciseRow(exercise: ex) }
            }
            .listStyle(.plain)
            .searchable(text: $query, prompt: s.t("Search in English or Persian"))
            .navigationTitle(s.t("Library"))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { creating = true } label: { Image(systemName: "plus") }.accessibilityLabel(s.t("New exercise"))
                }
            }
            .sheet(isPresented: $creating, onDismiss: reload) {
                ExerciseEditorView(exercise: Exercise(name: .init(), isCustom: true))
            }
            .task(id: "\(query)|\(app.dataVersion)|\(s.language.rawValue)") { reload() }
        }
    }

    private func reload() {
        let found = (try? app.repository.searchExercises(query)) ?? []
        exercises = found.sorted { $0.name.resolved(s.language).localizedCompare($1.name.resolved(s.language)) == .orderedAscending }
    }
}

struct ExerciseRow: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var s
    let exercise: Exercise

    var body: some View {
        HStack(spacing: 12) {
            ExerciseThumbnail(asset: exercise.mediaIDs.first.flatMap { try? app.repository.media(id: $0) }, locator: app.locator)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: exercise.name.resolved(s.language)).font(.headline)
                Text(verbatim: exercise.name.resolved(s.language == .persian ? .english : .persian))
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(verbatim: exercise.primaryMuscles.map(s.muscleText).joined(separator: " · "))
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 2)
    }
}

struct ExerciseDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var s
    @Environment(\.dismiss) private var dismiss
    let exerciseID: UUID
    var compact = false
    @State private var exercise: Exercise?
    @State private var editing = false

    var body: some View {
        let content = ScrollView {
            if let ex = exercise {
                VStack(alignment: .leading, spacing: 16) {
                    let media = ex.mediaIDs.first.flatMap { try? app.repository.media(id: $0) }
                    ExerciseDemoView(asset: media, locator: app.locator)
                        .frame(height: 280)
                        .clipShape(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
                    if let attribution = media?.attribution, !attribution.isEmpty {
                        Text(verbatim: attribution).font(.caption2).foregroundStyle(.tertiary)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: ex.name.resolved(s.language)).font(.title.bold())
                        Text(verbatim: ex.name.resolved(s.language == .persian ? .english : .persian)).foregroundStyle(.secondary)
                    }
                    FlowRow {
                        ForEach(ex.primaryMuscles, id: \.self) { Pill(text: s.muscleText($0), tint: Theme.accent) }
                        ForEach(ex.secondaryMuscles, id: \.self) { Pill(text: s.muscleText($0)) }
                        ForEach(ex.equipment, id: \.self) { Pill(text: s.equipmentText($0), systemImage: "dumbbell") }
                    }
                    textSection(s.t("How to do it"), ex.instructions)
                    textSection(s.t("Common mistakes"), ex.commonMistakes)
                }
                .padding(Theme.gutter)
            }
        }
        .background(Theme.background)
        .task(id: app.dataVersion) { exercise = try? app.repository.exercise(id: exerciseID) }
        .sheet(isPresented: $editing, onDismiss: { app.dataChanged() }) {
            if let exercise { ExerciseEditorView(exercise: exercise) }
        }

        if compact {
            NavigationStack {
                content.toolbar { ToolbarItem(placement: .confirmationAction) { Button(s.t("Done")) { dismiss() } } }
            }
        } else {
            content.toolbar { ToolbarItem(placement: .primaryAction) { Button(s.t("Edit")) { editing = true } } }
        }
    }

    @ViewBuilder
    private func textSection(_ title: String, _ text: LocalizedText) -> some View {
        let body = text.resolved(s.language)
        if !body.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeader(title: title)
                Text(verbatim: body).font(.body).lineSpacing(4)
                    .environment(\.layoutDirection, text.fa.isEmpty && s.language == .persian ? .leftToRight : s.isRTL ? .rightToLeft : .leftToRight)
            }
        }
    }
}

/// Create or edit an exercise (names, muscles, equipment, instructions).
struct ExerciseEditorView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var s
    @Environment(\.dismiss) private var dismiss
    @State var exercise: Exercise

    var body: some View {
        NavigationStack {
            Form {
                Section(s.t("Name")) {
                    TextField(s.t("Persian name"), text: $exercise.name.fa)
                        .environment(\.layoutDirection, .rightToLeft)
                    TextField(s.t("English name"), text: $exercise.name.en)
                        .environment(\.layoutDirection, .leftToRight)
                }
                Section(s.t("Primary muscles")) {
                    multiPicker(MuscleGroup.allCases, selection: $exercise.primaryMuscles, label: s.muscleText)
                }
                Section(s.t("Equipment")) {
                    multiPicker(Equipment.allCases, selection: $exercise.equipment, label: s.equipmentText)
                }
                Section(s.t("How to do it")) {
                    TextField(s.t("Persian"), text: $exercise.instructions.fa, axis: .vertical).lineLimit(3...8)
                    TextField(s.t("English"), text: $exercise.instructions.en, axis: .vertical).lineLimit(3...8)
                }
                Section(s.t("Common mistakes")) {
                    TextField(s.t("Persian"), text: $exercise.commonMistakes.fa, axis: .vertical).lineLimit(2...6)
                    TextField(s.t("English"), text: $exercise.commonMistakes.en, axis: .vertical).lineLimit(2...6)
                }
            }
            .navigationTitle(exercise.name.isEmpty ? s.t("New exercise") : exercise.name.resolved(s.language))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(s.t("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("Save")) {
                        app.perform { try app.repository.save(exercise) }
                        app.dataChanged()
                        dismiss()
                    }
                    .disabled(exercise.name.isEmpty)
                }
            }
        }
    }

    private func multiPicker<T: Hashable>(_ all: [T], selection: Binding<[T]>, label: @escaping (T) -> String) -> some View {
        FlowRow {
            ForEach(all, id: \.self) { item in
                let on = selection.wrappedValue.contains(item)
                Button {
                    if on { selection.wrappedValue.removeAll { $0 == item } } else { selection.wrappedValue.append(item) }
                } label: {
                    Text(verbatim: label(item)).font(.subheadline)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background((on ? Theme.accent : Color.secondary).opacity(on ? 0.9 : 0.15), in: Capsule())
                        .foregroundStyle(on ? Theme.accentInk : .primary)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

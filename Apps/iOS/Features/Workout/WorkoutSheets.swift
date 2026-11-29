import SwiftUI
import GymDomain
import GymCore

/// All exercises of the day: jump to any exercise, see/edit logged sets, unskip.
struct ExerciseListSheet: View {
    @Environment(AppSettings.self) private var s
    @Environment(\.dismiss) private var dismiss
    let model: ActiveWorkoutModel
    @State private var editing: SetRef?

    var body: some View {
        NavigationStack {
            List {
                ForEach(model.session.daySnapshot.blocks) { block in
                    if block.kind == .activity, let a = block.activity {
                        Section {
                            Label {
                                VStack(alignment: .leading) {
                                    Text(verbatim: a.title.resolved(s.language))
                                    if let d = a.duration { Text(verbatim: s.durationRangeText(d)).font(.caption).foregroundStyle(.secondary) }
                                }
                            } icon: { Image(systemName: "figure.walk") }
                        }
                    } else {
                        Section(block.kind == .single ? "" : (block.kind == .superset ? s.t("Superset") : s.t("Circuit"))) {
                            ForEach(block.exercises) { pe in exerciseRow(pe) }
                        }
                    }
                }
            }
            .navigationTitle(s.t("All exercises"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button(s.t("Done")) { dismiss() } } }
            .sheet(item: Binding(get: { editing.map(EditTarget.init) }, set: { editing = $0?.ref })) { target in
                EditSetSheet(model: model, ref: target.ref)
            }
        }
    }

    private func exerciseRow(_ pe: PlannedExercise) -> some View {
        let ex = model.exercise(pe.exerciseID)
        let skipped = model.state.skippedExercises.contains(pe.id)
        let isCurrent = model.currentStep?.ref.plannedExerciseID == pe.id
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(verbatim: s.displayName(pe, ex))
                    .font(.headline)
                    .strikethrough(skipped)
                    .foregroundStyle(isCurrent ? Theme.accent : .primary)
                Spacer()
                if skipped {
                    Button(s.t("Unskip")) { model.unskip(pe.id) }.font(.caption.bold())
                } else if !isCurrent {
                    Button(s.t("Go")) { model.focus(pe.id); dismiss() }.font(.caption.bold())
                }
            }
            HStack(spacing: 6) {
                ForEach(Array(pe.sets.enumerated()), id: \.offset) { i, _ in
                    let ref = SetRef(plannedExerciseID: pe.id, setIndex: i)
                    Button { editing = ref } label: {
                        Text(verbatim: model.state.result(for: ref).map(s.resultText) ?? s.num(i + 1))
                            .font(.caption.monospacedDigit())
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background((model.state.result(for: ref) != nil ? Theme.accent : Color.secondary).opacity(0.18), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 4)
    }

    struct EditTarget: Identifiable {
        let ref: SetRef
        var id: String { "\(ref.plannedExerciseID)-\(ref.setIndex)" }
    }
}

/// Correct a logged set after the fact.
struct EditSetSheet: View {
    @Environment(AppSettings.self) private var s
    @Environment(\.dismiss) private var dismiss
    let model: ActiveWorkoutModel
    let ref: SetRef
    @State private var weight = ""
    @State private var reps = ""
    @State private var duration = ""

    var body: some View {
        NavigationStack {
            Form {
                TextField(s.t("Weight (kg)"), text: $weight).keyboardType(.decimalPad)
                TextField(s.t("Reps"), text: $reps).keyboardType(.numberPad)
                TextField(s.t("Seconds"), text: $duration).keyboardType(.numberPad)
                if model.state.result(for: ref) != nil {
                    Button(s.t("Clear this set"), role: .destructive) { model.clearSet(ref); dismiss() }
                }
            }
            .navigationTitle(s.t("Set %@", s.num(ref.setIndex + 1)))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(s.t("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("Save")) {
                        model.editSet(ref, result: SetResult(reps: PersianText.parseInt(reps), weightKg: PersianText.parseDecimal(weight),
                                                             durationSeconds: PersianText.parseInt(duration)))
                        dismiss()
                    }
                }
            }
            .onAppear {
                let r = model.state.result(for: ref)
                weight = r?.weightKg.map(s.dec) ?? ""
                reps = r?.reps.map(s.num) ?? ""
                duration = r?.durationSeconds.map(s.num) ?? ""
            }
        }
        .presentationDetents([.medium])
    }
}

/// Big keypad that accepts Persian or Latin digits.
struct NumericEntrySheet: View {
    @Environment(AppSettings.self) private var s
    @Environment(\.dismiss) private var dismiss
    let field: NumericField
    let initial: String
    let onDone: (String) -> Void
    @State private var text = ""

    private let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "⌫"]

    var body: some View {
        VStack(spacing: 14) {
            Text(verbatim: text.isEmpty ? "—" : display(text))
                .font(.system(size: 52, weight: .bold, design: .rounded)).monospacedDigit()
                .frame(maxWidth: .infinity)
                .padding(.top, 20)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(keys, id: \.self) { key in
                    Button { tap(key) } label: {
                        Text(verbatim: key == "." ? (s.language == .persian ? "٫" : ".") : display(key))
                            .font(.title.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 56)
                            .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(key == "." && !field.allowsDecimal)
                    .opacity(key == "." && !field.allowsDecimal ? 0.3 : 1)
                }
            }
            Button(s.t("Done")) { onDone(text); dismiss() }.buttonStyle(BigButtonStyle(height: 56))
        }
        .padding(Theme.gutter)
        .environment(\.layoutDirection, .leftToRight)   // keypad keeps phone-keypad order in both languages
        .onAppear { text = PersianText.asciiDigits(initial) }
    }

    private func display(_ t: String) -> String {
        s.language == .persian ? PersianText.persianDigits(t).replacingOccurrences(of: ".", with: "٫") : t
    }

    private func tap(_ key: String) {
        switch key {
        case "⌫": if !text.isEmpty { text.removeLast() }
        case ".": if !text.contains(".") { text += text.isEmpty ? "0." : "." }
        default: if text.count < 6 { text += key }
        }
    }
}

struct WorkoutSummaryView: View {
    @Environment(AppSettings.self) private var s
    let summary: WorkoutSummary
    let title: String
    let onClose: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "trophy.fill").font(.system(size: 56)).foregroundStyle(Theme.accent).padding(.top, 24)
                Text(verbatim: s.t("Workout saved")).font(.largeTitle.bold())
                Text(verbatim: title).foregroundStyle(.secondary)
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        stat(s.t("Total"), s.calendar.duration(summary.totalSeconds))
                        stat(s.t("Work"), s.calendar.duration(summary.workSeconds))
                    }
                    GridRow {
                        stat(s.t("Rest"), s.calendar.duration(summary.restSeconds))
                        stat(s.t("Sets"), s.num(summary.setsCompleted))
                    }
                    GridRow {
                        stat(s.t("Volume"), s.t("%@ kg", s.dec(summary.volumeKg.rounded())))
                        stat(s.t("Skipped"), s.num(summary.setsSkipped))
                    }
                    GridRow {
                        stat(s.t("Warm-up / cardio"), s.calendar.duration(summary.activitySeconds))
                        Color.clear.frame(maxWidth: .infinity, minHeight: 1)
                    }
                }
                if !summary.records.isEmpty {
                    Card {
                        VStack(alignment: .leading, spacing: 6) {
                            Label(s.t("New personal records"), systemImage: "star.fill").font(.headline).foregroundStyle(Theme.accent)
                            Text(verbatim: s.t("%@ new records", s.num(summary.records.count))).foregroundStyle(.secondary)
                        }
                    }
                }
                Button(s.t("Done"), action: onClose).buttonStyle(BigButtonStyle())
            }
            .padding(Theme.gutter)
        }
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(spacing: 4) {
            Text(verbatim: value).font(.title2.bold().monospacedDigit())
            Text(verbatim: label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 80)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

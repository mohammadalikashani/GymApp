import SwiftUI
import GymDomain
import GymCore

/// Manual plan creation/editing: days, blocks (single, superset, circuit, activity), sets, rest, tempo, notes.
struct PlanEditorView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var s
    @Environment(\.dismiss) private var dismiss
    @State var plan: WorkoutPlan

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(s.t("Plan name"), text: $plan.title)
                    TextField(s.t("Trainer"), text: Binding(get: { plan.trainerName ?? "" }, set: { plan.trainerName = $0.isEmpty ? nil : $0 }))
                    TextField(s.t("Notes"), text: $plan.notes, axis: .vertical).lineLimit(2...6)
                }
                Section(s.t("Days")) {
                    ForEach($plan.days) { $day in
                        NavigationLink {
                            DayEditorView(day: $day)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(verbatim: day.name.isEmpty ? s.t("Untitled day") : day.name)
                                Text(verbatim: s.t("%@ exercises", s.num(day.blocks.reduce(0) { $0 + $1.exercises.count })))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .onMove { plan.days.move(fromOffsets: $0, toOffset: $1) }
                    .onDelete { plan.days.remove(atOffsets: $0) }
                    Button(s.t("Add day"), systemImage: "plus") {
                        plan.days.append(PlanDay(name: s.t("Day %@", s.num(plan.days.count + 1))))
                    }
                }
            }
            .navigationTitle(plan.title.isEmpty ? s.t("New plan") : plan.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(s.t("Cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(s.t("Save")) {
                        app.perform {
                            try app.repository.save(plan)
                            if plan.status == .active { try app.repository.activate(planID: plan.id) }
                        }
                        app.dataChanged()
                        dismiss()
                    }
                    .disabled(plan.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                ToolbarItem(placement: .bottomBar) { EditButton() }
            }
        }
    }
}

struct DayEditorView: View {
    @Environment(AppSettings.self) private var s
    @Environment(AppModel.self) private var app
    @Binding var day: PlanDay
    @State private var picking: PickMode?
    @State private var exercises: [UUID: Exercise] = [:]

    enum PickMode: String, Identifiable { case single, superset; var id: String { rawValue } }

    var body: some View {
        Form {
            Section {
                TextField(s.t("Day name"), text: $day.name)
                TextField(s.t("Notes for this day"), text: $day.notes, axis: .vertical).lineLimit(1...5)
            }
            Section(s.t("Exercises")) {
                ForEach($day.blocks) { $block in
                    NavigationLink { BlockEditorView(block: $block, exercises: exercises) } label: { blockLabel(block) }
                }
                .onMove { day.blocks.move(fromOffsets: $0, toOffset: $1) }
                .onDelete { day.blocks.remove(atOffsets: $0) }
            }
            Section {
                Button(s.t("Add exercise"), systemImage: "plus") { picking = .single }
                Button(s.t("Add superset / circuit"), systemImage: "arrow.triangle.2.circlepath") { picking = .superset }
                Button(s.t("Add warm-up / cardio"), systemImage: "figure.walk") {
                    day.blocks.append(PlanBlock(kind: .activity, activity: Activity(title: .init(en: "Warm-up", fa: "گرم کردن"),
                                                                                     duration: .init(seconds: 600))))
                }
            }
        }
        .navigationTitle(day.name)
        .toolbar { EditButton() }
        .sheet(item: $picking) { mode in
            ExercisePickerView(allowsMultiple: mode == .superset) { picked in
                let planned = picked.map { ex in
                    PlannedExercise.uniform(exerciseID: ex.id, count: ex.defaultSets ?? 3,
                                            target: ex.defaultTarget ?? .range(10, 12),
                                            rest: mode == .superset ? .none : (ex.defaultRest ?? .seconds(60)))
                }
                if mode == .superset, planned.count >= 2 {
                    var members = planned
                    for i in members[members.count - 1].sets.indices { members[members.count - 1].sets[i].restAfter = .seconds(60) }
                    day.blocks.append(PlanBlock(kind: members.count == 2 ? .superset : .circuit, exercises: members))
                } else {
                    day.blocks += planned.map { PlanBlock.single($0) }
                }
            }
        }
        .task(id: app.dataVersion) { exercises = (try? app.repository.exercisesByID()) ?? [:] }
    }

    @ViewBuilder
    private func blockLabel(_ block: PlanBlock) -> some View {
        if block.kind == .activity, let a = block.activity {
            Label(a.title.resolved(s.language), systemImage: "figure.walk")
        } else {
            VStack(alignment: .leading, spacing: 2) {
                if block.kind != .single {
                    Text(verbatim: block.kind == .superset ? s.t("Superset") : s.t("Circuit")).font(.caption.bold()).foregroundStyle(Theme.accent)
                }
                ForEach(block.exercises) { pe in
                    PlannedExerciseRow(planned: pe, exercise: exercises[pe.exerciseID])
                }
            }
        }
    }
}

struct BlockEditorView: View {
    @Environment(AppSettings.self) private var s
    @Binding var block: PlanBlock
    let exercises: [UUID: Exercise]

    var body: some View {
        Form {
            if block.kind == .activity {
                ActivityEditor(activity: Binding(get: { block.activity ?? Activity(title: .init()) }, set: { block.activity = $0 }))
            } else {
                ForEach($block.exercises) { $pe in
                    Section {
                        PlannedExerciseEditor(planned: $pe)
                    } header: {
                        Text(verbatim: exercises[pe.exerciseID]?.name.resolved(s.language) ?? "?")
                    }
                }
                if block.kind != .single {
                    Section { Text(verbatim: s.t("Rest is taken after the last exercise of each round.")).font(.footnote).foregroundStyle(.secondary) }
                }
            }
            Section(s.t("Notes")) { TextField(s.t("Notes"), text: $block.notes, axis: .vertical) }
        }
        .navigationTitle(block.kind == .activity ? s.t("Activity") : s.t("Exercise"))
    }
}

struct ActivityEditor: View {
    @Environment(AppSettings.self) private var s
    @Binding var activity: Activity

    var body: some View {
        Section(s.t("Activity")) {
            TextField(s.t("Persian"), text: $activity.title.fa)
            TextField(s.t("English"), text: $activity.title.en)
            Stepper(value: Binding(get: { (activity.duration?.maxSeconds ?? 0) / 60 },
                                   set: { activity.duration = $0 > 0 ? DurationRange(seconds: $0 * 60) : nil }), in: 0...60) {
                Text(verbatim: s.t("Duration") + ": " + (activity.duration.map { s.durationRangeText($0) } ?? "—"))
            }
            RestEditor(rest: $activity.restAfter)
        }
    }
}

/// Edit sets of one planned exercise. "Apply to all" keeps uniform prescriptions quick to enter.
struct PlannedExerciseEditor: View {
    @Environment(AppSettings.self) private var s
    @Binding var planned: PlannedExercise
    @State private var tempoText = ""

    var body: some View {
        TextField(s.t("Name as the trainer wrote it"), text: Binding(get: { planned.title ?? "" },
                                                                    set: { planned.title = $0.isEmpty ? nil : $0 }), axis: .vertical)
        Stepper(value: Binding(get: { planned.sets.count }, set: setCount), in: 1...12) {
            Text(verbatim: s.t("Sets") + ": " + s.num(planned.sets.count))
        }
        TextField(s.t("Tempo (e.g. 1-0-2)"), text: $tempoText)
            .keyboardType(.numbersAndPunctuation)
            .onChange(of: tempoText) { _, v in planned.tempo = Tempo(PersianText.asciiDigits(v)) }
            .onAppear { tempoText = planned.tempo?.description ?? "" }
        TextField(s.t("Notes"), text: $planned.notes, axis: .vertical)
        ForEach($planned.sets) { $set in
            DisclosureGroup {
                Picker(s.t("Type"), selection: $set.kind) {
                    ForEach(SetKind.allCases, id: \.self) { Text(verbatim: s.setKindText($0)).tag($0) }
                }
                RepTargetEditor(target: $set.target)
                RestEditor(rest: $set.restAfter)
                if set.id == planned.sets.first?.id && planned.sets.count > 1 {
                    Button(s.t("Apply to all sets")) {
                        for i in planned.sets.indices { planned.sets[i].target = set.target; planned.sets[i].restAfter = set.restAfter }
                    }
                }
            } label: {
                let i = (planned.sets.firstIndex { $0.id == set.id } ?? 0) + 1
                HStack {
                    Text(verbatim: s.t("Set %@", s.num(i)))
                    Spacer()
                    Text(verbatim: s.repTargetText(set.target)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func setCount(_ n: Int) {
        if n > planned.sets.count, let last = planned.sets.last {
            planned.sets += (planned.sets.count..<n).map { _ in PlannedSet(kind: last.kind, target: last.target, restAfter: last.restAfter) }
        } else if n < planned.sets.count {
            planned.sets.removeLast(planned.sets.count - n)
        }
    }
}

struct RepTargetEditor: View {
    @Environment(AppSettings.self) private var s
    @Binding var target: RepTarget

    enum Kind: String, CaseIterable { case exact, range, duration, failure, unspecified }

    private var kind: Binding<Kind> {
        Binding(get: {
            switch target {
            case .exact: .exact
            case .range: .range
            case .duration: .duration
            case .failure: .failure
            case .unspecified: .unspecified
            }
        }, set: { k in
            switch k {
            case .exact: target = .exact(12)
            case .range: target = .range(10, 12)
            case .duration: target = .duration(.init(seconds: 30))
            case .failure: target = .failure(hint: nil)
            case .unspecified: target = .unspecified
            }
        })
    }

    var body: some View {
        Picker(s.t("Target"), selection: kind) {
            Text(verbatim: s.t("Reps")).tag(Kind.exact)
            Text(verbatim: s.t("Range")).tag(Kind.range)
            Text(verbatim: s.t("Time")).tag(Kind.duration)
            Text(verbatim: s.t("Failure")).tag(Kind.failure)
            Text(verbatim: s.t("By feel")).tag(Kind.unspecified)
        }
        switch target {
        case .exact(let n):
            Stepper(value: Binding(get: { n }, set: { target = .exact($0) }), in: 1...100) { Text(verbatim: s.repTargetText(target)) }
        case .range(let lo, let hi):
            Stepper(value: Binding(get: { lo }, set: { target = .range($0, max($0, hi)) }), in: 1...100) { Text(verbatim: s.t("From %@", s.num(lo))) }
            Stepper(value: Binding(get: { hi }, set: { target = .range(min(lo, $0), $0) }), in: 1...100) { Text(verbatim: s.t("To %@", s.num(hi))) }
        case .duration(let r):
            Stepper(value: Binding(get: { r.maxSeconds }, set: { target = .duration(.init(seconds: $0)) }), in: 5...600, step: 5) {
                Text(verbatim: s.durationRangeText(r))
            }
        case .failure, .unspecified:
            EmptyView()
        }
    }
}

struct RestEditor: View {
    @Environment(AppSettings.self) private var s
    @Binding var rest: RestPrescription

    var body: some View {
        switch rest {
        case .range(let r):
            Stepper(value: Binding(get: { r.minSeconds }, set: { rest = .range(.init(minSeconds: $0, maxSeconds: max($0, r.maxSeconds))) }),
                    in: 0...600, step: 15) {
                Text(verbatim: s.t("Rest from %@", s.seconds(r.minSeconds)))
            }
            Stepper(value: Binding(get: { r.maxSeconds }, set: { rest = .range(.init(minSeconds: min(r.minSeconds, $0), maxSeconds: $0)) }),
                    in: 0...600, step: 15) {
                Text(verbatim: s.t("Rest to %@", s.seconds(r.maxSeconds)))
            }
            Button(s.t("No rest")) { rest = .none }.font(.footnote)
        case .none, .unspecified:
            HStack {
                Text(verbatim: s.restText(rest)).foregroundStyle(.secondary)
                Spacer()
                Button(s.t("Set rest")) { rest = .seconds(60) }
            }
        }
    }
}

struct ExercisePickerView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var s
    @Environment(\.dismiss) private var dismiss
    let allowsMultiple: Bool
    let onPick: ([Exercise]) -> Void
    @State private var query = ""
    @State private var results: [Exercise] = []
    @State private var selected: [Exercise] = []

    var body: some View {
        NavigationStack {
            List(results) { ex in
                Button {
                    if allowsMultiple {
                        if let i = selected.firstIndex(where: { $0.id == ex.id }) { selected.remove(at: i) } else { selected.append(ex) }
                    } else {
                        onPick([ex]); dismiss()
                    }
                } label: {
                    HStack {
                        ExerciseRow(exercise: ex)
                        if let i = selected.firstIndex(where: { $0.id == ex.id }) {
                            Spacer()
                            Text(verbatim: s.num(i + 1)).font(.headline).foregroundStyle(Theme.accentInk)
                                .frame(width: 28, height: 28).background(Theme.accent, in: Circle())
                        }
                    }
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: s.t("Search in English or Persian"))
            .navigationTitle(allowsMultiple ? s.t("Pick 2 or more") : s.t("Pick exercise"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(s.t("Cancel")) { dismiss() } }
                if allowsMultiple {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(s.t("Add")) { onPick(selected); dismiss() }.disabled(selected.count < 2)
                    }
                }
            }
            .task(id: query) { results = (try? app.repository.searchExercises(query)) ?? [] }
        }
    }
}

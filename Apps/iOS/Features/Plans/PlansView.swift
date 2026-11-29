import SwiftUI
import UniformTypeIdentifiers
import GymDomain
import GymCore
import GymPersistence

/// A plan file: the plan plus any custom exercises it references. Used for import/export.
struct PlanBundle: Codable {
    var formatVersion = 1
    var plan: WorkoutPlan
    var exercises: [Exercise] = []
}

struct PlansView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var s
    @State private var plans: [WorkoutPlan] = []
    @State private var editing: WorkoutPlan?
    @State private var importing = false
    @State private var importMessage: String?

    var body: some View {
        NavigationStack {
            List {
                let active = plans.filter { $0.status == .active }
                let others = plans.filter { $0.status != .active }
                if !active.isEmpty {
                    Section(s.t("Active")) { ForEach(active) { planLink($0) } }
                }
                if !others.isEmpty {
                    Section(s.t("Other plans")) { ForEach(others) { planLink($0) } }
                }
                if plans.isEmpty {
                    ContentUnavailableView(s.t("No plans yet"), systemImage: "list.clipboard",
                                           description: Text(verbatim: s.t("Create a plan or import a plan file.")))
                }
            }
            .navigationTitle(s.t("Plans"))
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button(s.t("New plan"), systemImage: "square.and.pencil") {
                            editing = WorkoutPlan(title: "", status: plans.contains { $0.status == .active } ? .draft : .active,
                                                  days: [PlanDay(name: s.t("Day %@", s.num(1)))])
                        }
                        Button(s.t("Import plan file"), systemImage: "square.and.arrow.down") { importing = true }
                    } label: { Image(systemName: "plus") }
                }
            }
            .sheet(item: $editing, onDismiss: reload) { PlanEditorView(plan: $0) }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { importFile($0) }
            .alert(importMessage ?? "", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {}
            .task(id: app.dataVersion) { reload() }
        }
    }

    private func planLink(_ plan: WorkoutPlan) -> some View {
        NavigationLink { PlanDetailView(planID: plan.id) } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: plan.title.isEmpty ? s.t("Untitled plan") : plan.title).font(.headline)
                Text(verbatim: s.t("%@ days", s.num(plan.days.count)) + (plan.status == .archived ? " · " + s.t("Archived") : ""))
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private func reload() { plans = (try? app.repository.plans()) ?? [] }

    private func importFile(_ result: Result<URL, Error>) {
        guard let url = try? result.get() else { importMessage = s.t("Could not import this file."); return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { importMessage = s.t("Could not import this file."); return }
        switch app.importPlan(data: data) {
        case .imported: importMessage = s.t("Plan imported. Open it to review and activate.")
        case .unknownExercises(let n): importMessage = s.t("This plan references %@ unknown exercises.", s.num(n))
        case .invalid: importMessage = s.t("Could not import this file.")
        }
    }
}

struct PlanDetailView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var s
    let planID: UUID
    @State private var plan: WorkoutPlan?
    @State private var exercises: [UUID: Exercise] = [:]
    @State private var editing: WorkoutPlan?
    @State private var readiness: OfflineReadiness?

    var body: some View {
        List {
            if let plan {
                Section {
                    if plan.status != .active {
                        Button(s.t("Make active plan"), systemImage: "checkmark.circle") {
                            app.perform { try app.repository.activate(planID: plan.id) }
                            app.dataChanged()
                        }
                    }
                    if let readiness {
                        Label {
                            Text(verbatim: readiness.isReady
                                 ? s.t("Ready offline · %@/%@ demos", s.num(readiness.exercisesWithMedia), s.num(readiness.exercisesTotal))
                                 : s.t("%@ demos missing on this device", s.num(readiness.missingMedia.count)))
                        } icon: {
                            Image(systemName: readiness.isReady ? "checkmark.icloud.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(readiness.isReady ? Theme.accent : Theme.warning)
                        }
                    }
                    if !plan.notes.isEmpty { Text(verbatim: plan.notes).font(.callout).foregroundStyle(.secondary) }
                }
                ForEach(plan.days) { day in
                    Section {
                        ForEach(day.blocks) { block in blockRow(block) }
                        Button {
                            app.startWorkout(plan: plan, day: day)
                        } label: {
                            Label(s.t("Start this day"), systemImage: "play.fill").font(.headline)
                        }
                        .disabled(app.activeWorkout != nil)
                    } header: {
                        Text(verbatim: day.name)
                    } footer: {
                        if !day.notes.isEmpty { Text(verbatim: day.notes) }
                    }
                }
            }
        }
        .navigationTitle(plan?.title ?? "")
        .toolbar {
            ToolbarItem(placement: .primaryAction) { Button(s.t("Edit")) { editing = plan } }
            if let plan {
                ToolbarItem(placement: .secondaryAction) {
                    ShareLink(item: PlanFile(bundle: PlanBundle(plan: plan, exercises: plan.referencedExercises(in: exercises).filter(\.isCustom))),
                              preview: SharePreview(plan.title))
                }
            }
        }
        .sheet(item: $editing, onDismiss: { app.dataChanged() }) { PlanEditorView(plan: $0) }
        .task(id: app.dataVersion) {
            plan = try? app.repository.plan(id: planID)
            exercises = (try? app.repository.exercisesByID()) ?? [:]
            if let plan { readiness = try? OfflineReadiness.check(plan: plan, repository: app.repository, locator: app.locator) }
        }
    }

    @ViewBuilder
    private func blockRow(_ block: PlanBlock) -> some View {
        switch block.kind {
        case .activity:
            if let a = block.activity {
                Label {
                    Text(verbatim: a.title.resolved(s.language) + (a.duration.map { " · " + s.durationRangeText($0) } ?? ""))
                } icon: { Image(systemName: "figure.walk") }
                .foregroundStyle(.secondary)
            }
        default:
            VStack(alignment: .leading, spacing: 6) {
                if block.kind != .single {
                    Text(verbatim: block.kind == .superset ? s.t("Superset") : s.t("Circuit"))
                        .font(.caption.bold()).foregroundStyle(Theme.accent)
                }
                ForEach(block.exercises) { pe in
                    PlannedExerciseRow(planned: pe, exercise: exercises[pe.exerciseID])
                }
            }
        }
    }
}

/// Trainer's title + "3 × 12–15 · TUT 1-0-2 · Rest 45 s".
struct PlannedExerciseRow: View {
    @Environment(AppSettings.self) private var s
    let planned: PlannedExercise
    let exercise: Exercise?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: s.displayName(planned, exercise)).font(.body.weight(.semibold))
            let rest = planned.sets.last.map { s.restText($0.restAfter) }
            Text(verbatim: [s.planSummary(planned), planned.tempo.map { "TUT " + s.tempoShort($0) }, rest]
                .compactMap { $0 }.joined(separator: "  ·  "))
                .font(.subheadline).foregroundStyle(.secondary)
            if !planned.notes.isEmpty {
                Text(verbatim: planned.notes).font(.caption).foregroundStyle(Theme.warning)
            }
        }
        .padding(.vertical, 2)
    }
}

extension WorkoutPlan {
    func referencedExercises(in all: [UUID: Exercise]) -> [Exercise] {
        let ids = Set(days.flatMap { $0.blocks.flatMap { $0.exercises.map(\.exerciseID) } })
        return ids.compactMap { all[$0] }
    }
}

/// Transferable wrapper so plans can be shared/exported as .json files.
struct PlanFile: Transferable {
    let bundle: PlanBundle
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { file in
            let e = JSONEncoder()
            e.outputFormatting = [.prettyPrinted, .sortedKeys]
            return try e.encode(file.bundle)
        }
        .suggestedFileName { $0.bundle.plan.title.isEmpty ? "plan.json" : "\($0.bundle.plan.title).json" }
    }
}

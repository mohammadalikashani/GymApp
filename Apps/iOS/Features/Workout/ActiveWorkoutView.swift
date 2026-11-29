import SwiftUI
import GymDomain
import GymCore

/// The in-gym screen: one-handed, glanceable, minimal navigation.
struct ActiveWorkoutView: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var s
    @Bindable var model: ActiveWorkoutModel

    @State private var showExerciseList = false
    @State private var showDemo = false
    @State private var showFinishConfirm = false
    @State private var editingField: NumericField?
    @State private var completeTick = 0

    var body: some View {
        NavigationStack {
            Group {
                if let summary = model.summary {
                    WorkoutSummaryView(summary: summary, title: model.session.daySnapshot.name) { model.close() }
                } else {
                    content
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .toolbar { if model.summary == nil { toolbar } }
            .navigationBarTitleDisplayMode(.inline)
        }
        .sensoryFeedback(.success, trigger: completeTick)
        .sensoryFeedback(.warning, trigger: model.restFinishedTick)
        .sheet(isPresented: $showExerciseList) { ExerciseListSheet(model: model) }
        .sheet(isPresented: $showDemo) {
            if let step = model.currentStep { ExerciseDetailView(exerciseID: step.exerciseID, compact: true) }
        }
        .sheet(item: $editingField) { field in
            NumericEntrySheet(field: field, initial: initialValue(field)) { value in apply(value, to: field) }
                .presentationDetents([.height(420)])
        }
        .confirmationDialog(s.t("Finish workout?"), isPresented: $showFinishConfirm, titleVisibility: .visible) {
            Button(s.t("Finish and save")) { model.finish() }
            Button(s.t("Discard workout"), role: .destructive) { model.abandon() }
            Button(s.t("Keep going"), role: .cancel) {}
        } message: {
            let p = model.state.progress
            Text(verbatim: s.t("%@ of %@ sets done", s.num(p.setsCompleted), s.num(p.setsTotal)))
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { app.isWorkoutPresented = false } label: { Image(systemName: "chevron.down") }
                .accessibilityLabel(s.t("Minimize"))
        }
        ToolbarItem(placement: .principal) {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let now = model.now
                VStack(spacing: 0) {
                    Text(verbatim: s.calendar.duration(model.state.totalSeconds(now: now)))
                        .font(.headline.monospacedDigit())
                    Text(verbatim: model.state.status == .paused ? s.t("Paused") : s.t("Total"))
                        .font(.caption2).foregroundStyle(model.state.status == .paused ? Theme.warning : .secondary)
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                if model.state.status == .paused {
                    Button(s.t("Resume"), systemImage: "play.fill") { model.resume() }
                } else {
                    Button(s.t("Pause"), systemImage: "pause.fill") { model.pause() }
                }
                Button(s.t("All exercises"), systemImage: "list.bullet") { showExerciseList = true }
                Button(s.t("Finish workout"), systemImage: "flag.checkered") { showFinishConfirm = true }
            } label: { Image(systemName: "ellipsis.circle").font(.title3) }
        }
    }

    // MARK: Main content

    @ViewBuilder
    private var content: some View {
        if let step = model.currentStep {
            ScrollView {
                VStack(spacing: 14) {
                    ProgressHeader(model: model)
                    currentExerciseCard(step)
                    TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                        if let rest = model.state.currentRest(now: model.now) {
                            RestPanel(rest: rest, model: model)
                        } else {
                            inputPanel(step)
                        }
                    }
                    secondaryActions
                    if let next = model.nextStep { NextUpCard(step: next, model: model) }
                }
                .padding(.horizontal, Theme.gutter)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        } else {
            allDone
        }
    }

    private func currentExerciseCard(_ step: WorkoutSequence.Step) -> some View {
        let ex = model.exercise(step.exerciseID)
        let pe = model.plannedExercise(step.ref.plannedExerciseID)
        let pos = model.setPosition(step)
        let block = model.state.sequence.block(containing: step.ref.plannedExerciseID)
        return VStack(alignment: .leading, spacing: 12) {
            Button { showDemo = true } label: {
                ExerciseDemoView(asset: ex?.mediaIDs.first.flatMap { try? app.repository.media(id: $0) }, locator: app.locator)
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .padding(8).background(.ultraThinMaterial, in: Circle()).padding(8)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(s.t("Show demonstration"))

            VStack(alignment: .leading, spacing: 2) {
                if block?.kind == .superset || block?.kind == .circuit {
                    Text(verbatim: block?.kind == .superset ? s.t("Superset") : s.t("Circuit"))
                        .font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                }
                Text(verbatim: ex?.name.resolved(s.language) ?? "—")
                    .font(.title2.weight(.bold))
                let other = ex?.name.resolved(s.language == .persian ? .english : .persian)
                if let other, other != ex?.name.resolved(s.language) {
                    Text(verbatim: other).font(.subheadline).foregroundStyle(.secondary)
                }
            }

            FlowRow {
                Pill(text: s.t("Set %@ of %@", s.num(pos.index), s.num(pos.total)), systemImage: "number", tint: Theme.accent)
                if step.plannedSet.kind != .working { Pill(text: s.setKindText(step.plannedSet.kind), tint: Theme.warning) }
                Pill(text: s.repTargetText(step.plannedSet.target), systemImage: "target", tint: .primary)
                if let tempo = pe?.tempo { Pill(text: s.tempoText(tempo), systemImage: "metronome", tint: .secondary) }
                Pill(text: s.restText(step.plannedSet.restAfter), systemImage: "timer", tint: Theme.rest)
            }

            PreviousPerformanceView(history: model.previous(step.exerciseID))
            suggestionView(step)

            if let notes = pe?.notes, !notes.isEmpty {
                Label { Text(verbatim: notes) } icon: { Image(systemName: "note.text") }
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
    }

    @ViewBuilder
    private func suggestionView(_ step: WorkoutSequence.Step) -> some View {
        switch model.suggestion(for: step) {
        case .increase(_, let to):
            Label(s.t("Suggestion: try %@", s.weightText(to)), systemImage: "arrow.up.right")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.suggestion)
        case .keep(let kg):
            Label(s.t("Suggestion: stay at %@", s.weightText(kg)), systemImage: "equal")
                .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.suggestion)
        case .none:
            EmptyView()
        }
    }

    private func inputPanel(_ step: WorkoutSequence.Step) -> some View {
        let timed = step.plannedSet.target.isTimeBased
        return VStack(spacing: 12) {
            HStack(spacing: 10) {
                ValueStepper(title: s.t("Weight"), valueText: model.draftWeight.map(s.dec) ?? "—", unit: s.t("kg"),
                             onMinus: { model.draftWeight = max(0, (model.draftWeight ?? 0) - model.weightIncrement) },
                             onPlus: { model.draftWeight = (model.draftWeight ?? 0) + model.weightIncrement },
                             onTapValue: { editingField = .weight })
                if timed {
                    ValueStepper(title: s.t("Seconds"), valueText: model.draftDuration.map(s.num) ?? "—", unit: s.t("s"),
                                 onMinus: { model.draftDuration = max(0, (model.draftDuration ?? 0) - 5) },
                                 onPlus: { model.draftDuration = (model.draftDuration ?? 0) + 5 },
                                 onTapValue: { editingField = .duration })
                } else {
                    ValueStepper(title: s.t("Reps"), valueText: model.draftReps.map(s.num) ?? "—", unit: s.t("reps"),
                                 onMinus: { model.draftReps = max(0, (model.draftReps ?? 0) - 1) },
                                 onPlus: { model.draftReps = (model.draftReps ?? 0) + 1 },
                                 onTapValue: { editingField = .reps })
                }
            }
            Button {
                completeTick += 1
                withAnimation(.snappy) { model.completeSet() }
            } label: {
                Label(s.t("Complete set"), systemImage: "checkmark")
            }
            .buttonStyle(BigButtonStyle(height: 72))
            .disabled(model.state.status == .paused)
        }
    }

    private var secondaryActions: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(s.restPresets, id: \.self) { sec in
                    Button(s.seconds(sec)) { model.startRest(seconds: sec) }
                }
            } label: {
                Label(s.t("Start rest"), systemImage: "timer")
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            Button { withAnimation { model.skipExercise() } } label: {
                Label(s.t("Skip exercise"), systemImage: "forward.end")
            }
            .buttonStyle(TonalButtonStyle(tint: Theme.warning))
        }
        .font(.headline)
    }

    private var allDone: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "checkmark.seal.fill").font(.system(size: 72)).foregroundStyle(Theme.accent)
            Text(verbatim: s.t("All sets done")).font(.title.bold())
            Button { model.finish() } label: { Label(s.t("Finish and save"), systemImage: "flag.checkered") }
                .buttonStyle(BigButtonStyle())
            Button(s.t("All exercises")) { showExerciseList = true }
            Spacer()
        }
        .padding(Theme.gutter)
    }

    // MARK: Numeric entry

    private func initialValue(_ field: NumericField) -> String {
        switch field {
        case .weight: model.draftWeight.map(s.dec) ?? ""
        case .reps: model.draftReps.map(s.num) ?? ""
        case .duration: model.draftDuration.map(s.num) ?? ""
        }
    }

    private func apply(_ text: String, to field: NumericField) {
        switch field {
        case .weight: model.draftWeight = PersianText.parseDecimal(text)
        case .reps: model.draftReps = PersianText.parseInt(text)
        case .duration: model.draftDuration = PersianText.parseInt(text)
        }
    }
}

enum NumericField: String, Identifiable {
    case weight, reps, duration
    var id: String { rawValue }
    var allowsDecimal: Bool { self == .weight }
}

// MARK: - Pieces

struct ProgressHeader: View {
    @Environment(AppSettings.self) private var s
    let model: ActiveWorkoutModel

    var body: some View {
        let p = model.state.progress
        VStack(spacing: 8) {
            ProgressView(value: p.fraction).tint(Theme.accent)
            HStack {
                Text(verbatim: s.t("%@/%@ exercises", s.num(p.exercisesCompleted + p.exercisesSkipped), s.num(p.exercisesTotal)))
                Spacer()
                Text(verbatim: s.t("%@/%@ sets", s.num(p.setsCompleted), s.num(p.setsTotal)))
            }
            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
        .padding(.top, 4)
    }
}

struct PreviousPerformanceView: View {
    @Environment(AppSettings.self) private var s
    let history: [PastPerformance]

    var body: some View {
        if history.isEmpty {
            Text(verbatim: s.t("First time — no previous data")).font(.footnote).foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(history.enumerated()), id: \.offset) { i, perf in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(verbatim: i == 0 ? s.t("Last") : s.calendar.mediumDate(perf.date))
                            .font(.caption.weight(.bold)).foregroundStyle(.secondary)
                            .frame(minWidth: 44, alignment: .leading)
                        Text(verbatim: perf.sets.filter { $0.status == .completed }.map { s.resultText($0.result) }.joined(separator: "  ·  "))
                            .font(.subheadline.monospacedDigit())
                            .lineLimit(2)
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }
}

struct RestPanel: View {
    @Environment(AppSettings.self) private var s
    let rest: SessionState.RestStatus
    let model: ActiveWorkoutModel

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().stroke(Theme.rest.opacity(0.18), lineWidth: 14)
                Circle()
                    .trim(from: 0, to: rest.totalSeconds > 0 ? rest.remainingSeconds / Double(rest.totalSeconds) : 0)
                    .stroke(Theme.rest, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.25), value: rest.remainingSeconds)
                VStack(spacing: 2) {
                    Text(verbatim: s.t("Rest")).font(.headline).foregroundStyle(Theme.rest)
                    Text(verbatim: s.calendar.duration(rest.remainingSeconds.rounded(.up)))
                        .font(.system(size: 64, weight: .bold, design: .rounded)).monospacedDigit()
                    if rest.isPaused { Text(verbatim: s.t("Paused")).font(.caption).foregroundStyle(Theme.warning) }
                }
            }
            .frame(width: 230, height: 230)
            .environment(\.layoutDirection, .leftToRight)

            HStack(spacing: 10) {
                Button { model.extendRest(15) } label: { Text(verbatim: "+" + s.seconds(15)) }
                    .buttonStyle(TonalButtonStyle(tint: Theme.rest, height: 60))
                Button { model.extendRest(30) } label: { Text(verbatim: "+" + s.seconds(30)) }
                    .buttonStyle(TonalButtonStyle(tint: Theme.rest, height: 60))
            }
            Button { withAnimation { model.skipRest() } } label: { Label(s.t("Skip rest"), systemImage: "forward.fill") }
                .buttonStyle(BigButtonStyle(color: Theme.rest, ink: .black, height: 64))
        }
        .padding(16)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
    }
}

struct NextUpCard: View {
    @Environment(AppModel.self) private var app
    @Environment(AppSettings.self) private var s
    let step: WorkoutSequence.Step
    let model: ActiveWorkoutModel

    var body: some View {
        let ex = model.exercise(step.exerciseID)
        let pe = model.plannedExercise(step.ref.plannedExerciseID)
        HStack(spacing: 12) {
            ExerciseThumbnail(asset: ex?.mediaIDs.first.flatMap { try? app.repository.media(id: $0) }, locator: app.locator, size: 56)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: s.t("Next")).font(.caption.weight(.bold)).foregroundStyle(.secondary)
                Text(verbatim: ex?.name.resolved(s.language) ?? "—").font(.headline).lineLimit(1)
                if let pe { Text(verbatim: s.planSummary(pe)).font(.subheadline).foregroundStyle(.secondary) }
            }
            Spacer()
        }
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
    }
}

/// Simple wrapping row for pills.
struct FlowRow: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += size.width + spacing
            rowH = max(rowH, size.height)
        }
        return CGSize(width: width == .infinity ? x : width, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let size = v.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowH = max(rowH, size.height)
        }
    }
}

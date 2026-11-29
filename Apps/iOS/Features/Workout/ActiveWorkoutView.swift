import SwiftUI
import GymDomain
import GymCore

/// The in-gym screen. Designed for one hand and a tired brain:
/// what to do (title + Set/Reps/TUT/Rest) at the top, what you did (weight/reps + Complete) pinned under the thumb.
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
                } else if let step = model.currentStep {
                    if model.isTimed(step) { activity(step) } else { workout(step) }
                } else {
                    allDone
                }
            }
            .background(Theme.background.ignoresSafeArea())
            .toolbar { if model.summary == nil { toolbar } }
            .navigationBarTitleDisplayMode(.inline)
        }
        .sensoryFeedback(.success, trigger: completeTick)
        .sensoryFeedback(.warning, trigger: model.restFinishedTick)
        .sensoryFeedback(.impact(weight: .light), trigger: model.countdownTick)
        .sheet(isPresented: $showExerciseList) { ExerciseListSheet(model: model) }
        .sheet(isPresented: $showDemo) {
            if let step = model.currentStep { ExerciseDetailView(exerciseID: step.exerciseID, compact: true) }
        }
        .sheet(item: $editingField) { field in
            NumericEntrySheet(field: field, initial: initialValue(field)) { value in apply(value, to: field) }
                .presentationDetents([.height(440)])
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

    // MARK: Layout

    private func workout(_ step: WorkoutSequence.Step) -> some View {
        ScrollView {
            VStack(spacing: 12) {
                ProgressHeader(model: model)
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    if let rest = model.state.currentRest(now: model.now) {
                        RestCard(rest: rest, model: model)
                    }
                }
                exerciseHeader(step)
                PrescriptionStrip(step: step, model: model)
                PreviousPerformanceView(history: model.previous(step.exerciseID))
                trainerNotes(step)
                suggestionView(step)
                if let next = model.nextStep { NextUpLine(step: next, model: model) }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 12)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) { controls(step) }
    }

    /// Timed step (warm-up/cardio, or a hold like plank/bird-dog): big timer, Start → Done (any time).
    private func activity(_ step: WorkoutSequence.Step) -> some View {
        let a = step.activity
        let ex = a?.linkedExerciseID.flatMap { model.exercise($0) } ?? (a == nil ? model.exercise(step.exerciseID) : nil)
        let pe = model.plannedExercise(step.ref.plannedExerciseID)
        let block = model.state.sequence.block(containing: step.ref.plannedExerciseID)
        return ScrollView {
            VStack(spacing: 14) {
                ProgressHeader(model: model)
                TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                    if let rest = model.state.currentRest(now: model.now) { RestCard(rest: rest, model: model) }
                }
                HStack(alignment: .top, spacing: 12) {
                    ExerciseDemoView(asset: ex?.mediaIDs.first.flatMap { try? app.repository.media(id: $0) },
                                     locator: app.locator, contentMode: .fill)
                        .frame(width: 84, height: 84)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        if a != nil {
                            Text(verbatim: s.t("Warm-up / cardio")).font(.caption.weight(.bold)).foregroundStyle(Theme.warning)
                        } else if let block, block.kind == .superset || block.kind == .circuit {
                            Text(verbatim: block.kind == .superset ? s.t("Superset") : s.t("Circuit"))
                                .font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                        }
                        Text(verbatim: a?.title.resolved(s.language) ?? s.displayName(pe, ex)).font(.title3.weight(.bold))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: 8) {
                    if a != nil {
                        infoCell(s.t("Time"), a?.duration.map { s.durationRangeText($0) } ?? "—", .primary)
                    } else {
                        infoCell(s.t("Set"), "\(s.num(step.ref.setIndex + 1))/\(s.num(pe?.sets.count ?? 1))", Theme.accent)
                        infoCell(s.t("Target"), s.targetShort(step.plannedSet.target), .primary)
                    }
                    infoCell(s.t("Rest after"), step.endsRound ? s.restShort(step.plannedSet.restAfter) : s.t("Next move"), Theme.rest)
                }
                if a == nil {
                    PreviousPerformanceView(history: model.previous(step.exerciseID))
                    trainerNotes(step)
                }
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in ActivityTimer(step: step, model: model) }
                if let next = model.nextStep { NextUpLine(step: next, model: model) }
            }
            .padding(.horizontal, Theme.gutter)
            .padding(.bottom, 12)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom) {
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                let started = model.state.activityStarts[step.ref] != nil
                VStack(spacing: 8) {
                    if started {
                        Button { completeTick += 1; withAnimation(.snappy) { model.completeTimer() } } label: {
                            Label(s.t("Done"), systemImage: "checkmark")
                        }
                        .buttonStyle(BigButtonStyle(height: 66))
                    } else {
                        Button { model.startTimer() } label: { Label(s.t("Start timer"), systemImage: "play.fill") }
                            .buttonStyle(BigButtonStyle(height: 66))
                        if step.isActivity {
                            Button(s.t("Skip")) { withAnimation { model.skipExercise() } }
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(model.state.status == .paused)
                .padding(.horizontal, Theme.gutter).padding(.top, 10).padding(.bottom, 6)
                .background(Theme.background)
            }
        }
    }

    private func infoCell(_ label: String, _ value: String, _ tint: Color) -> some View {
        VStack(spacing: 4) {
            Text(verbatim: label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            Text(verbatim: value).font(.headline.monospacedDigit()).foregroundStyle(tint).lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func exerciseHeader(_ step: WorkoutSequence.Step) -> some View {
        let ex = model.exercise(step.exerciseID)
        let pe = model.plannedExercise(step.ref.plannedExerciseID)
        let block = model.state.sequence.block(containing: step.ref.plannedExerciseID)
        return Button { showDemo = true } label: {
            HStack(alignment: .top, spacing: 12) {
                ExerciseDemoView(asset: ex?.mediaIDs.first.flatMap { try? app.repository.media(id: $0) },
                                 locator: app.locator, contentMode: .fill)
                    .frame(width: 84, height: 84)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    if let block, block.kind == .superset || block.kind == .circuit {
                        Text(verbatim: block.kind == .superset ? s.t("Superset") : s.t("Circuit"))
                            .font(.caption.weight(.bold)).foregroundStyle(Theme.accent)
                    }
                    Text(verbatim: s.displayName(pe, ex))
                        .font(.title3.weight(.bold))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let ex, pe?.title != nil {
                        Text(verbatim: ex.name.resolved(s.language == .persian ? .english : .persian))
                            .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "play.circle.fill").font(.title2).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint(s.t("Show demonstration"))
    }

    @ViewBuilder
    private func trainerNotes(_ step: WorkoutSequence.Step) -> some View {
        let pe = model.plannedExercise(step.ref.plannedExerciseID)
        let block = model.state.sequence.block(containing: step.ref.plannedExerciseID)
        let notes = [pe?.notes, block?.notes].compactMap { $0 }.filter { !$0.isEmpty }
        if !notes.isEmpty {
            Label { Text(verbatim: notes.joined(separator: "\n")) } icon: { Image(systemName: "exclamationmark.bubble.fill") }
                .font(.subheadline).foregroundStyle(Theme.warning)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func suggestionView(_ step: WorkoutSequence.Step) -> some View {
        switch model.suggestion(for: step) {
        case .increase(_, let to):
            Label(s.t("Suggestion: try %@", s.weightText(to)), systemImage: "arrow.up.right")
                .font(.footnote.weight(.semibold)).foregroundStyle(Theme.suggestion)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .keep, .none:
            EmptyView()
        }
    }

    /// Pinned bottom controls: weight + reps (or seconds) and the big Complete button.
    private func controls(_ step: WorkoutSequence.Step) -> some View {
        let timed = step.plannedSet.target.isTimeBased
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                NumberBox(title: s.t("Weight"), unit: s.t("kg"),
                          value: model.draftWeight.map(s.dec),
                          placeholder: s.t("Tap to enter"),
                          onTap: { editingField = .weight },
                          onMinus: { model.draftWeight = max(0, (model.draftWeight ?? 0) - model.weightIncrement) },
                          onPlus: { model.draftWeight = (model.draftWeight ?? 0) + model.weightIncrement })
                if timed {
                    NumberBox(title: s.t("Seconds"), unit: s.t("s"), value: model.draftDuration.map(s.num),
                              placeholder: s.t("Tap to enter"),
                              onTap: { editingField = .duration },
                              onMinus: { model.draftDuration = max(0, (model.draftDuration ?? 0) - 5) },
                              onPlus: { model.draftDuration = (model.draftDuration ?? 0) + 5 })
                } else {
                    NumberBox(title: s.t("Reps"), unit: s.t("reps"), value: model.draftReps.map(s.num),
                              placeholder: s.t("Tap to enter"),
                              onTap: { editingField = .reps },
                              onMinus: { model.draftReps = max(0, (model.draftReps ?? 0) - 1) },
                              onPlus: { model.draftReps = (model.draftReps ?? 0) + 1 })
                }
            }
            Button {
                completeTick += 1
                withAnimation(.snappy) { model.completeSet() }
            } label: {
                let pos = model.setPosition(step)
                Label(s.t("Complete set %@", s.num(pos.index)), systemImage: "checkmark")
            }
            .buttonStyle(BigButtonStyle(height: 66))
            .disabled(model.state.status == .paused)
        }
        .padding(.horizontal, Theme.gutter)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(Theme.background.shadow(.drop(color: .black.opacity(0.35), radius: 12, y: -4)))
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
                VStack(spacing: 0) {
                    Text(verbatim: s.calendar.duration(model.state.totalSeconds(now: model.now)))
                        .font(.headline.monospacedDigit())
                    Text(verbatim: model.state.status == .paused ? s.t("Paused") : s.t("Total"))
                        .font(.caption2).foregroundStyle(model.state.status == .paused ? Theme.warning : .secondary)
                }
            }
        }
        ToolbarItem(placement: .topBarTrailing) {
            Menu {
                Button(s.t("All exercises"), systemImage: "list.bullet") { showExerciseList = true }
                Menu(s.t("Start rest"), systemImage: "timer") {
                    ForEach(s.restPresets, id: \.self) { sec in Button(s.seconds(sec)) { model.startRest(seconds: sec) } }
                }
                Button(s.t("Skip exercise"), systemImage: "forward.end") { withAnimation { model.skipExercise() } }
                Divider()
                if model.state.status == .paused {
                    Button(s.t("Resume"), systemImage: "play.fill") { model.resume() }
                } else {
                    Button(s.t("Pause"), systemImage: "pause.fill") { model.pause() }
                }
                Button(s.t("Finish workout"), systemImage: "flag.checkered") { showFinishConfirm = true }
            } label: { Image(systemName: "ellipsis.circle").font(.title3) }
        }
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

/// Big countdown for a warm-up / cardio step. Counts down the trainer's time, then counts up the overtime.
struct ActivityTimer: View {
    @Environment(AppSettings.self) private var s
    let step: WorkoutSequence.Step
    let model: ActiveWorkoutModel

    var body: some View {
        let running = model.state.runningActivity(now: model.now)
        let target = step.plannedSet.target.timerTargetSeconds
        let elapsed = running?.elapsedSeconds ?? 0
        let over = target.map { elapsed > Double($0) } ?? false
        ZStack {
            Circle().stroke(Theme.warning.opacity(0.18), lineWidth: 14)
            Circle()
                .trim(from: 0, to: target.map { min(1, elapsed / Double(max($0, 1))) } ?? 0)
                .stroke(over ? Theme.accent : Theme.warning, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 2) {
                Text(verbatim: running == nil ? s.t("Ready") : (over ? s.t("Time is up") : (target == nil ? s.t("Elapsed") : s.t("Remaining"))))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(over ? Theme.accent : .secondary)
                Text(verbatim: timeText(running: running, target: target, elapsed: elapsed, over: over))
                    .font(.system(size: 56, weight: .bold, design: .rounded)).monospacedDigit()
                    .environment(\.layoutDirection, .leftToRight)
                if running?.isPaused == true { Text(verbatim: s.t("Paused")).font(.caption).foregroundStyle(Theme.warning) }
            }
        }
        .frame(width: 230, height: 230)
        .padding(.vertical, 6)
        .sensoryFeedback(.warning, trigger: over)
    }

    private func timeText(running: SessionState.ActivityStatus?, target: Int?, elapsed: TimeInterval, over: Bool) -> String {
        guard running != nil else { return target.map { s.calendar.duration(TimeInterval($0)) } ?? s.calendar.duration(0) }
        guard let target else { return s.calendar.duration(elapsed) }
        return over ? "+" + s.calendar.duration(elapsed - Double(target)) : s.calendar.duration((Double(target) - elapsed).rounded(.up))
    }
}

/// Four labelled cells: Set · Reps · TUT · Rest — the whole prescription at a glance.
struct PrescriptionStrip: View {
    @Environment(AppSettings.self) private var s
    let step: WorkoutSequence.Step
    let model: ActiveWorkoutModel

    var body: some View {
        let pos = model.setPosition(step)
        let pe = model.plannedExercise(step.ref.plannedExerciseID)
        let rest = model.state.sequence.restSeconds(after: step.ref, policy: s.restRangePolicy) == 0 && !step.endsRound
            ? s.t("Next move") : s.restShort(step.plannedSet.restAfter)
        HStack(spacing: 8) {
            cell(s.t("Set"), "\(s.num(pos.index))/\(s.num(pos.total))", Theme.accent)
            cell(s.t("Reps"), s.targetShort(step.plannedSet.target), .primary)
            cell("TUT", s.tempoShort(pe?.tempo), .primary)
            cell(s.t("Rest"), rest, Theme.rest)
        }
        if step.plannedSet.kind != .working {
            Text(verbatim: s.setKindText(step.plannedSet.kind)).font(.caption.bold()).foregroundStyle(Theme.warning)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func cell(_ label: String, _ value: String, _ tint: Color) -> some View {
        VStack(spacing: 4) {
            Text(verbatim: label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1)
            Text(verbatim: value)
                .font(.headline.monospacedDigit()).foregroundStyle(tint)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, minHeight: 58)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Big tappable number with small − / + on the sides.
struct NumberBox: View {
    let title: String
    let unit: String
    let value: String?
    let placeholder: String
    let onTap: () -> Void
    let onMinus: () -> Void
    let onPlus: () -> Void

    var body: some View {
        VStack(spacing: 2) {
            Text(verbatim: title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                small("minus", onMinus)
                Button(action: onTap) {
                    VStack(spacing: 0) {
                        if let value {
                            Text(verbatim: value)
                                .font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.5)
                            Text(verbatim: unit).font(.caption2).foregroundStyle(.secondary)
                        } else {
                            Text(verbatim: placeholder).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.accent)
                                .multilineTextAlignment(.center).frame(minHeight: 50)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                small("plus", onPlus)
            }
        }
        .padding(.vertical, 8).padding(.horizontal, 6)
        .background(Theme.surfaceRaised, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func small(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.headline.weight(.bold))
                .frame(width: 40, height: 40).background(Theme.surface, in: Circle())
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: value)
    }
}

/// Compact rest timer shown at the top while resting. Inputs stay usable underneath.
struct RestCard: View {
    @Environment(AppSettings.self) private var s
    let rest: SessionState.RestStatus
    let model: ActiveWorkoutModel

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().stroke(Theme.rest.opacity(0.2), lineWidth: 8)
                Circle()
                    .trim(from: 0, to: rest.totalSeconds > 0 ? rest.remainingSeconds / Double(rest.totalSeconds) : 0)
                    .stroke(Theme.rest, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Text(verbatim: s.calendar.duration(rest.remainingSeconds.rounded(.up)))
                    .font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
                    .environment(\.layoutDirection, .leftToRight)
            }
            .frame(width: 104, height: 104)
            VStack(spacing: 8) {
                Text(verbatim: rest.isPaused ? s.t("Paused") : s.t("Rest"))
                    .font(.headline).foregroundStyle(rest.isPaused ? Theme.warning : Theme.rest)
                    .frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 8) {
                    Button { model.extendRest(15) } label: { Text(verbatim: "+" + s.num(15)) }
                        .buttonStyle(TonalButtonStyle(tint: Theme.rest, height: 44))
                    Button { model.extendRest(30) } label: { Text(verbatim: "+" + s.num(30)) }
                        .buttonStyle(TonalButtonStyle(tint: Theme.rest, height: 44))
                }
                Button { withAnimation { model.skipRest() } } label: { Label(s.t("Skip rest"), systemImage: "forward.fill") }
                    .buttonStyle(BigButtonStyle(color: Theme.rest, ink: .black, height: 44))
            }
        }
        .padding(12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Theme.corner, style: .continuous).stroke(Theme.rest.opacity(0.5), lineWidth: 1.5))
    }
}

struct ProgressHeader: View {
    @Environment(AppSettings.self) private var s
    let model: ActiveWorkoutModel

    var body: some View {
        let p = model.state.progress
        VStack(spacing: 6) {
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
        VStack(alignment: .leading, spacing: 6) {
            if history.isEmpty {
                Text(verbatim: s.t("First time — no previous data")).font(.footnote).foregroundStyle(.secondary)
            }
            ForEach(Array(history.enumerated()), id: \.offset) { i, perf in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: i == 0 ? s.t("Last") : s.calendar.mediumDate(perf.date))
                        .font(.caption.weight(.bold)).foregroundStyle(.secondary)
                        .frame(minWidth: 52, alignment: .leading)
                    Text(verbatim: perf.sets.filter { $0.status == .completed }.map { s.resultText($0.result) }.joined(separator: "  ·  "))
                        .font(.subheadline.monospacedDigit()).lineLimit(2)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct NextUpLine: View {
    @Environment(AppSettings.self) private var s
    let step: WorkoutSequence.Step
    let model: ActiveWorkoutModel

    var body: some View {
        let pe = model.plannedExercise(step.ref.plannedExerciseID)
        HStack(spacing: 6) {
            Text(verbatim: s.t("Next")).font(.caption.weight(.bold)).foregroundStyle(.secondary)
            Text(verbatim: s.displayName(pe, model.exercise(step.exerciseID))).font(.footnote).lineLimit(1)
            Spacer(minLength: 4)
            if let pe { Text(verbatim: s.planSummary(pe)).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
        }
        .padding(.horizontal, 4)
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

import SwiftUI
import GymDomain
import GymCore

enum WatchTheme {
    static let accent = Color(red: 0.776, green: 1.0, blue: 0.282)
    static let rest = Color(red: 0.35, green: 0.70, blue: 1.0)
    static let warm = Color(red: 1.0, green: 0.62, blue: 0.25)
}

struct WatchRootView: View {
    @Environment(WatchAppModel.self) private var app
    @Environment(AppSettings.self) private var s

    var body: some View {
        if let workout = app.activeWorkout {
            WatchWorkoutView(model: workout)
        } else {
            NavigationStack {
                if let plan = app.activePlan, let next = app.nextDay(in: plan) {
                    List {
                        Section {
                            Button { app.startWorkout(plan: plan, day: next) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: s.t("Next workout")).font(.caption2).foregroundStyle(WatchTheme.accent)
                                    Text(verbatim: next.name).font(.headline)
                                    Label(s.t("Start"), systemImage: "play.fill").font(.caption).foregroundStyle(.secondary)
                                }
                                .padding(.vertical, 4)
                            }
                        }
                        Section(s.t("Other days")) {
                            ForEach(plan.days.filter { $0.id != next.id }) { day in
                                Button(day.name) { app.startWorkout(plan: plan, day: day) }
                            }
                        }
                    }
                    .navigationTitle("Tamrin")
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "iphone.and.arrow.forward").font(.title2).foregroundStyle(WatchTheme.accent)
                        Text(verbatim: s.t("Open Tamrin on your iPhone to send your plan."))
                            .font(.footnote).multilineTextAlignment(.center)
                    }
                    .padding()
                }
            }
        }
    }
}

struct WatchWorkoutView: View {
    @Environment(WatchAppModel.self) private var app
    @Environment(AppSettings.self) private var s
    @Bindable var model: WatchWorkoutModel
    @State private var showMenu = false

    var body: some View {
        NavigationStack {
            Group {
                if model.isFinished {
                    finished
                } else if let step = model.currentStep {
                    TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                        if let rest = model.state.currentRest(now: model.now) {
                            WatchRestView(rest: rest, model: model)
                        } else if step.isActivity {
                            WatchActivityView(step: step, model: model)
                        } else {
                            WatchSetView(step: step, model: model)
                        }
                    }
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: "checkmark.seal.fill").font(.title).foregroundStyle(WatchTheme.accent)
                        Button(s.t("Finish and save")) { model.finish() }.tint(WatchTheme.accent)
                    }
                }
            }
            .toolbar {
                if !model.isFinished {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { showMenu = true } label: { Image(systemName: "ellipsis").foregroundStyle(.white) }
                            .tint(Color.white.opacity(0.18))
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        if let bpm = app.health.heartRate {
                            Label("\(s.num(Int(bpm)))", systemImage: "heart.fill").font(.caption2).foregroundStyle(.red)
                        }
                    }
                }
            }
            .sheet(isPresented: $showMenu) { WatchMenu(model: model) }
        }
    }

    private var finished: some View {
        ScrollView {
            VStack(spacing: 6) {
                Image(systemName: "trophy.fill").font(.title2).foregroundStyle(WatchTheme.accent)
                Text(verbatim: model.state.status == .finished ? s.t("Workout saved") : s.t("Discard workout")).font(.headline)
                if let end = model.state.end {
                    Text(verbatim: s.calendar.duration(model.state.totalSeconds(now: end))).font(.title3.monospacedDigit())
                    Text(verbatim: s.t("%@/%@ sets", s.num(model.state.progress.setsCompleted), s.num(model.state.progress.setsTotal)))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button(s.t("Done")) { app.workoutEnded() }.tint(WatchTheme.accent)
            }
        }
    }
}

/// Weight/reps with the Digital Crown, and a big ✓.
struct WatchSetView: View {
    @Environment(AppSettings.self) private var s
    let step: WorkoutSequence.Step
    @Bindable var model: WatchWorkoutModel
    enum Field { case weight, reps }
    @State private var field: Field = .weight
    @FocusState private var crownFocused: Bool

    var body: some View {
        let timed = step.plannedSet.target.isTimeBased
        let pe = model.plannedExercise(step.ref.plannedExerciseID)
        VStack(spacing: 4) {
            Text(verbatim: model.title(step))
                .font(.system(size: 15, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: [s.t("Set %@", "\(s.num(step.ref.setIndex + 1))/\(s.num(pe?.sets.count ?? 1))"),
                            s.targetShort(step.plannedSet.target)].joined(separator: " · "))
                .font(.caption2).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                box(title: s.t("kg"), value: model.draftWeight > 0 ? s.dec(model.draftWeight) : "—", selected: field == .weight) { field = .weight }
                box(title: timed ? s.t("s") : s.t("reps"),
                    value: s.num(Int((timed ? model.draftSeconds : model.draftReps).rounded())),
                    selected: field == .reps) { field = .reps }
            }
            .focusable()
            .focused($crownFocused)
            .digitalCrownRotation(crownBinding(timed: timed), from: 0, through: field == .weight ? 400 : (timed ? 600 : 100),
                                  by: field == .weight ? model.weightStep : (timed ? 5 : 1),
                                  sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
            Button { model.completeSet() } label: {
                Image(systemName: "checkmark").font(.title3.bold()).foregroundStyle(.black).frame(maxWidth: .infinity)
            }
            .tint(WatchTheme.accent)
            .buttonStyle(.borderedProminent)
            .disabled(model.state.status == .paused)
        }
        .onAppear { crownFocused = true }
    }

    private func crownBinding(timed: Bool) -> Binding<Double> {
        switch field {
        case .weight: $model.draftWeight
        case .reps: timed ? $model.draftSeconds : $model.draftReps
        }
    }

    private func box(title: String, value: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(verbatim: value).font(.system(size: 24, weight: .bold, design: .rounded)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(verbatim: title).font(.system(size: 10)).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 50)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08)))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(selected ? WatchTheme.accent : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
    }
}

struct WatchRestView: View {
    @Environment(AppSettings.self) private var s
    let rest: SessionState.RestStatus
    let model: WatchWorkoutModel

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                Circle().stroke(WatchTheme.rest.opacity(0.2), lineWidth: 7)
                Circle()
                    .trim(from: 0, to: rest.totalSeconds > 0 ? rest.remainingSeconds / Double(rest.totalSeconds) : 0)
                    .stroke(WatchTheme.rest, style: StrokeStyle(lineWidth: 7, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                VStack(spacing: 0) {
                    Text(verbatim: s.t("Rest")).font(.caption2).foregroundStyle(WatchTheme.rest)
                    Text(verbatim: s.calendar.duration(rest.remainingSeconds.rounded(.up)))
                        .font(.system(size: 30, weight: .bold, design: .rounded)).monospacedDigit()
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            .frame(width: 110, height: 110)
            if let next = model.currentStep {
                Text(verbatim: model.title(next)).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(spacing: 6) {
                Button("+\(s.num(15))") { model.extendRest(15) }.tint(WatchTheme.rest)
                Button { model.skipRest() } label: { Image(systemName: "forward.fill") }.tint(WatchTheme.rest)
            }
        }
    }
}

struct WatchActivityView: View {
    @Environment(AppSettings.self) private var s
    let step: WorkoutSequence.Step
    let model: WatchWorkoutModel

    var body: some View {
        let running = model.state.runningActivity(now: model.now)
        let target: Int? = { if case .duration(let r) = step.plannedSet.target { return r.maxSeconds } else { return nil } }()
        VStack(spacing: 6) {
            Text(verbatim: model.title(step)).font(.system(size: 13, weight: .semibold)).lineLimit(3).minimumScaleFactor(0.7)
            Text(verbatim: timeText(running, target))
                .font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                .foregroundStyle(WatchTheme.warm)
                .environment(\.layoutDirection, .leftToRight)
            if running == nil {
                Button(s.t("Start timer")) { model.startActivity() }.tint(WatchTheme.accent).buttonStyle(.borderedProminent)
            } else {
                Button(s.t("Done")) { model.completeActivity() }.tint(WatchTheme.accent).buttonStyle(.borderedProminent)
            }
        }
    }

    private func timeText(_ running: SessionState.ActivityStatus?, _ target: Int?) -> String {
        guard let running else { return target.map { s.calendar.duration(TimeInterval($0)) } ?? "0:00" }
        guard let target else { return s.calendar.duration(running.elapsedSeconds) }
        let left = Double(target) - running.elapsedSeconds
        return left >= 0 ? s.calendar.duration(left.rounded(.up)) : "+" + s.calendar.duration(-left)
    }
}

struct WatchMenu: View {
    @Environment(AppSettings.self) private var s
    @Environment(\.dismiss) private var dismiss
    let model: WatchWorkoutModel

    var body: some View {
        List {
            if model.state.status == .paused {
                Button(s.t("Resume"), systemImage: "play.fill") { model.resume(); dismiss() }
            } else {
                Button(s.t("Pause"), systemImage: "pause.fill") { model.pause(); dismiss() }
            }
            Button(s.t("Skip exercise"), systemImage: "forward.end") { model.skipExercise(); dismiss() }
            Button(s.t("Finish and save"), systemImage: "flag.checkered") { model.finish(); dismiss() }
            Button(s.t("Discard workout"), systemImage: "trash", role: .destructive) { model.discard(); dismiss() }
        }
    }
}

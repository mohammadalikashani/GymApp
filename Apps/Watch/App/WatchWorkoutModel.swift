import Foundation
import Observation
import UserNotifications
import WatchKit
import GymDomain
import GymCore
import GymPersistence
import GymSync

/// One workout on the watch. Every tap is saved locally first, then queued to the phone.
@Observable
@MainActor
final class WatchWorkoutModel {
    private(set) var session: WorkoutSession
    private(set) var engine: WorkoutEngine
    private unowned let app: WatchAppModel
    private(set) var exercises: [UUID: Exercise] = [:]
    private var history: [UUID: [PastPerformance]] = [:]

    var draftWeight: Double = 0
    var draftReps: Double = 0
    var draftSeconds: Double = 0
    private var draftRef: SetRef?
    private var alertTask: Task<Void, Never>?
    private(set) var isFinished = false

    var state: SessionState { engine.state }
    var settings: AppSettings { app.settings }
    var now: EventTimestamp { app.clock.now() }

    init(starting plan: WorkoutPlan, day: PlanDay, app: WatchAppModel) throws {
        self.app = app
        let now = app.clock.now()
        let newSession = WorkoutSession(planID: plan.id, planDayID: day.id, planTitle: plan.title, daySnapshot: day,
                                        startedAt: now.wall, originDevice: .watch)
        session = newSession
        engine = WorkoutEngine(sessionID: newSession.id, deviceID: app.deviceID, day: day,
                               preferences: app.preferences, clock: app.clock)
        try app.repository.save(newSession)
        load()
        commit(engine.start())
        Task { await app.health.start(at: now.wall) }
    }

    init(resuming session: WorkoutSession, app: WatchAppModel) throws {
        self.app = app
        self.session = session
        engine = WorkoutEngine(sessionID: session.id, deviceID: app.deviceID, day: session.daySnapshot,
                               events: try app.repository.events(sessionID: session.id),
                               preferences: app.preferences, clock: app.clock)
        load()
        refreshDraft()
        scheduleAlerts()
    }

    private func load() {
        exercises = (try? app.repository.exercisesByID()) ?? [:]
        for id in Set(engine.state.sequence.steps.map(\.exerciseID)) {
            history[id] = PerformanceHistory.recent((try? app.repository.setLogs(exerciseID: id)) ?? [], exerciseID: id,
                                                    excludingSession: session.id, limit: 1)
        }
    }

    /// Called when the app becomes active: make sure the HealthKit session runs while we have a workout.
    func ensureHealthSession() {
        guard state.status == .active || state.status == .paused else { return }
        Task { await app.health.start(at: session.startedAt) }
    }

    // MARK: Derived

    var currentStep: WorkoutSequence.Step? { state.currentStep }
    func plannedExercise(_ id: UUID) -> PlannedExercise? { state.sequence.plannedExercise(id) }
    func exercise(_ id: UUID) -> Exercise? { exercises[id] }
    func lastTime(_ exerciseID: UUID) -> PastPerformance? { history[exerciseID]?.first }

    func title(_ step: WorkoutSequence.Step) -> String {
        if let a = step.activity { return a.title.resolved(settings.language) }
        return settings.displayName(plannedExercise(step.ref.plannedExerciseID), exercise(step.exerciseID))
    }

    var weightStep: Double {
        guard let step = currentStep else { return 2.5 }
        return OverloadRule().increment(for: exercise(step.exerciseID)?.equipment ?? [])
    }

    // MARK: Commands

    func completeSet() {
        guard let step = currentStep else { return }
        let timed = step.plannedSet.target.isTimeBased
        let result = SetResult(reps: timed ? nil : Int(draftReps.rounded()),
                               weightKg: draftWeight > 0 ? draftWeight : nil,
                               durationSeconds: timed ? Int(draftSeconds.rounded()) : nil)
        engine.preferences = app.preferences
        WKInterfaceDevice.current().play(.success)
        commit(engine.completeSet(result, ref: step.ref))
    }

    func startTimer() { commit(engine.startTimer()) }
    func completeTimer() {
        WKInterfaceDevice.current().play(.success)
        let weight = (currentStep?.isActivity == false && draftWeight > 0) ? draftWeight : nil
        commit(engine.completeTimer(weightKg: weight))
    }

    func isTimed(_ step: WorkoutSequence.Step) -> Bool {
        step.isActivity || step.plannedSet.target.isTimeBased || step.plannedSet.target.timerTargetSeconds != nil
            || exercise(step.exerciseID)?.isTimed == true
    }
    func extendRest(_ s: Int) { commit(engine.extendRest(by: s)) }
    func skipRest() { commit(engine.skipRest()) }
    func skipExercise() { commit(engine.skipExercise()) }
    func pause() { commit(engine.pause()); app.health.pause() }
    func resume() { commit(engine.resume()); app.health.resume() }

    func finish() { commit(engine.finish()) }
    func discard() { commit(engine.abandon()) }

    /// Events from the phone (live mirroring or late delivery).
    func merge(_ events: [SessionEvent]) {
        guard !engine.merge(events).isEmpty else { return }
        refreshDraft()
        scheduleAlerts()
        if state.status == .finished || state.status == .abandoned { wrapUp() }
    }

    // MARK: Plumbing

    private func commit(_ events: [SessionEvent]) {
        guard !events.isEmpty else { return }
        try? app.repository.append(events)                  // local first
        app.send(SessionSyncBatch(session: session, events: events))
        refreshDraft()
        scheduleAlerts()
        if state.status == .finished || state.status == .abandoned { wrapUp() }
    }

    private func wrapUp() {
        guard !isFinished else { return }
        isFinished = true
        alertTask?.cancel()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        let end = state.end?.wall ?? Date()
        session.status = state.status
        session.endedAt = end
        try? app.repository.save(session)
        if state.status == .finished {
            try? app.repository.replaceSetLogs(sessionID: session.id, with: state.setLogs(sessionID: session.id))
        }
        let save = state.status == .finished && app.saveToHealth
        Task { await app.health.end(at: end, save: save) }
    }

    private func refreshDraft() {
        guard let step = currentStep, step.ref != draftRef else { return }
        draftRef = step.ref
        let pe = step.ref.plannedExerciseID
        let earlier = (0..<step.ref.setIndex).reversed().compactMap { state.result(for: SetRef(plannedExerciseID: pe, setIndex: $0)) }.first
        let last = lastTime(step.exerciseID)?.sets
        let lastSame = last?.first { $0.setIndex == step.ref.setIndex && $0.status == .completed }?.result
            ?? last?.last { $0.status == .completed }?.result
        draftWeight = earlier?.weightKg ?? lastSame?.weightKg ?? step.plannedSet.targetWeightKg ?? 0
        switch step.plannedSet.target {
        case .exact(let n): draftReps = Double(n)
        case .range(_, let hi): draftReps = Double(lastSame?.reps.map { min($0, hi) } ?? hi)
        case .duration(let r): draftSeconds = Double(r.maxSeconds)
        case .failure(let hint): draftReps = Double(earlier?.reps ?? lastSame?.reps ?? 10); draftSeconds = Double(hint?.maxSeconds ?? 30)
        case .unspecified: draftReps = Double(earlier?.reps ?? lastSame?.reps ?? 12)
        }
    }

    /// Haptic + notification when rest (or a warm-up target) ends. The workout session keeps us running.
    private func scheduleAlerts() {
        alertTask?.cancel()
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        let end: Date
        let title: String
        if let rest = state.currentRest(now: now), let e = rest.endsAt {
            end = e; title = settings.t("Rest is over")
        } else if let a = state.runningActivity(now: now), let e = a.targetReachedAt {
            end = e; title = settings.t("Time is up")
        } else {
            return
        }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = currentStep.map(title(_:)) ?? ""
        content.sound = .default
        let interval = end.timeIntervalSinceNow
        if interval > 1 {
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "watch-rest", content: content,
                trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)))
        }
        alertTask = Task {
            for secondsLeft in [3.0, 2.0, 1.0] {               // 3-2-1 ticks on the wrist
                let wait = end.timeIntervalSinceNow - secondsLeft
                guard wait > -0.3 else { continue }
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled else { return }
                WKInterfaceDevice.current().play(.click)
            }
            let remaining = end.timeIntervalSinceNow
            if remaining > 0 { try? await Task.sleep(for: .seconds(remaining)) }
            guard !Task.isCancelled else { return }
            WKInterfaceDevice.current().play(.notification)
            try? await Task.sleep(for: .seconds(1.2))
            WKInterfaceDevice.current().play(.notification)
            UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        }
    }
}

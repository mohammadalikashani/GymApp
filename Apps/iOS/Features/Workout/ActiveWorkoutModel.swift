import Foundation
import Observation
import UserNotifications
import GymDomain
import GymCore
import GymPersistence
import GymSync

struct WorkoutSummary {
    var totalSeconds: TimeInterval
    var workSeconds: TimeInterval
    var restSeconds: TimeInterval
    var activitySeconds: TimeInterval
    var setsCompleted: Int
    var setsSkipped: Int
    var volumeKg: Double
    var records: [PersonalRecord]
}

/// Drives one workout: every tap becomes events that are saved before the UI updates.
@Observable
@MainActor
final class ActiveWorkoutModel {
    private(set) var session: WorkoutSession
    private(set) var engine: WorkoutEngine
    private unowned let app: AppModel
    private(set) var exercises: [UUID: Exercise] = [:]
    private var historyCache: [UUID: [PastPerformance]] = [:]

    // Input draft for the current set.
    var draftWeight: Double?
    var draftReps: Int?
    var draftDuration: Int?
    private var draftRef: SetRef?

    private(set) var summary: WorkoutSummary?
    /// Incremented when a rest timer runs out while the app is open (drives haptics).
    private(set) var restFinishedTick = 0
    /// Incremented on each 3-2-1 countdown beep (drives a light haptic).
    private(set) var countdownTick = 0
    private var restWatcher: Task<Void, Never>?

    var state: SessionState { engine.state }
    var settings: AppSettings { app.settings }

    // MARK: Lifecycle

    init(starting plan: WorkoutPlan, day: PlanDay, app: AppModel) throws {
        self.app = app
        let now = app.clock.now()
        let newSession = WorkoutSession(planID: plan.id, planDayID: day.id, planTitle: plan.title, daySnapshot: day,
                                        startedAt: now.wall, originDevice: .phone)
        session = newSession
        engine = WorkoutEngine(sessionID: newSession.id, deviceID: app.deviceID, day: day,
                               preferences: app.settings.workoutPreferences, clock: app.clock)
        try app.repository.save(session)
        try loadReferenceData()
        try commit(engine.start())
        RestNotifier.requestAuthorization()
    }

    init(resuming session: WorkoutSession, app: AppModel) throws {
        self.app = app
        self.session = session
        let events = try app.repository.events(sessionID: session.id)
        engine = WorkoutEngine(sessionID: session.id, deviceID: app.deviceID, day: session.daySnapshot, events: events,
                               preferences: app.settings.workoutPreferences, clock: app.clock)
        try loadReferenceData()
        refreshDraft()
        rescheduleRestAlerts()
        LiveActivityController.update(self)
    }

    private func loadReferenceData() throws {
        exercises = try app.repository.exercisesByID()
        for id in Set(engine.state.sequence.steps.map(\.exerciseID)) {
            historyCache[id] = PerformanceHistory.recent(try app.repository.setLogs(exerciseID: id), exerciseID: id,
                                                         excludingSession: session.id, limit: 2)
        }
    }

    // MARK: Derived

    var now: EventTimestamp { app.clock.now() }
    var currentStep: WorkoutSequence.Step? { state.currentStep }
    var nextStep: WorkoutSequence.Step? { state.nextStep }

    func exercise(_ id: UUID) -> Exercise? { exercises[id] }
    func previous(_ exerciseID: UUID) -> [PastPerformance] { historyCache[exerciseID] ?? [] }

    func suggestion(for step: WorkoutSequence.Step) -> OverloadSuggestion {
        guard settings.showSuggestions else { return .none }
        return Progression.suggestion(lastSession: previous(step.exerciseID).first,
                                      equipment: exercise(step.exerciseID)?.equipment ?? [], rule: OverloadRule())
    }

    func plannedExercise(_ id: UUID) -> PlannedExercise? { state.sequence.plannedExercise(id) }

    /// Steps of the same planned exercise, for the "Set 2 of 3" display.
    func setPosition(_ step: WorkoutSequence.Step) -> (index: Int, total: Int) {
        (step.ref.setIndex + 1, plannedExercise(step.ref.plannedExerciseID)?.sets.count ?? 1)
    }

    var weightIncrement: Double {
        guard let step = currentStep else { return 2.5 }
        return OverloadRule().increment(for: exercise(step.exerciseID)?.equipment ?? [])
    }

    // MARK: Commands

    func completeSet() {
        guard let step = currentStep else { return }
        let result = SetResult(reps: step.plannedSet.target.isTimeBased ? nil : draftReps,
                               weightKg: draftWeight,
                               durationSeconds: step.plannedSet.target.isTimeBased ? draftDuration : nil)
        syncPreferences()
        run { $0.completeSet(result, ref: step.ref) }
    }

    func editSet(_ ref: SetRef, result: SetResult) { run { $0.editSet(ref, result: result) } }
    func clearSet(_ ref: SetRef) { run { $0.clearSet(ref) } }
    func startRest(seconds: Int) { run { $0.startRest(seconds: seconds) } }
    func startTimer() { run { $0.startTimer() } }
    func completeTimer() {
        syncPreferences()
        let weight = currentStep.map { isTimed($0) && !$0.isActivity } == true ? draftWeight.flatMap { $0 > 0 ? $0 : nil } : nil
        run { $0.completeTimer(weightKg: weight) }
    }

    /// Steps that use a Start/Done timer: warm-ups, timed targets, "to failure (30–40 s)", and timed exercises.
    func isTimed(_ step: WorkoutSequence.Step) -> Bool {
        step.isActivity || step.plannedSet.target.isTimeBased || step.plannedSet.target.timerTargetSeconds != nil
            || exercise(step.exerciseID)?.isTimed == true
    }
    func extendRest(_ seconds: Int) { run { $0.extendRest(by: seconds) } }
    func skipRest() { run { $0.skipRest() } }
    func skipExercise() { run { $0.skipExercise() } }
    func unskip(_ plannedExerciseID: UUID) { run { $0.unskipExercise(plannedExerciseID) } }
    func focus(_ plannedExerciseID: UUID) { run { $0.focus(plannedExerciseID) } }
    func pause() { run { $0.pause() } }
    func resume() { run { $0.resume() } }
    func addNote(_ text: String) { run { $0.addNote(text) } }

    func finish() {
        run { $0.finish() }
        guard state.status == .finished else { return }
        app.perform {
            let now = self.now
            session.status = .finished
            session.endedAt = now.wall
            try app.repository.save(session)
            let logs = state.setLogs(sessionID: session.id)
            let history = try app.repository.allSetLogs().filter { $0.sessionID != session.id }
            try app.repository.replaceSetLogs(sessionID: session.id, with: logs)
            let setLogs = logs.filter { state.sequence.step(for: SetRef(plannedExerciseID: $0.plannedExerciseID, setIndex: $0.setIndex))?.isActivity != true }
            let completed = setLogs.filter { $0.status == .completed }
            summary = WorkoutSummary(
                totalSeconds: state.totalSeconds(now: now), workSeconds: state.workSeconds(now: now),
                restSeconds: state.restSeconds(now: now), activitySeconds: state.activitySeconds(now: now),
                setsCompleted: completed.count,
                setsSkipped: setLogs.count - completed.count,
                volumeKg: completed.reduce(0) { $0 + ($1.result.weightKg ?? 0) * Double($1.result.reps ?? 0) },
                records: PersonalRecords.newRecords(session: setLogs, history: history))
        }
    }

    /// Discard: keeps the raw events but marks the session abandoned (not in history).
    func abandon() {
        run { $0.abandon() }
        app.perform {
            session.status = .abandoned
            session.endedAt = now.wall
            try app.repository.save(session)
        }
        close()
    }

    /// Events from the watch, merged into the live workout.
    func merge(_ events: [SessionEvent]) {
        guard !engine.merge(events).isEmpty else { return }
        refreshDraft()
        rescheduleRestAlerts()
        if state.status == .finished || state.status == .abandoned {
            // Finished on the watch: history was written by the sync layer; just close this screen.
            if let s = try? app.repository.session(id: session.id) { session = s }
            restWatcher?.cancel()
            RestNotifier.cancel()
            LiveActivityController.end()
            app.workoutEnded()
        } else {
            LiveActivityController.update(self)
        }
    }

    func close() {
        restWatcher?.cancel()
        RestNotifier.cancel()
        LiveActivityController.end()
        app.workoutEnded()
    }

    // MARK: Plumbing

    private func syncPreferences() { engine.preferences = settings.workoutPreferences }

    private func run(_ command: (inout WorkoutEngine) -> [SessionEvent]) {
        let events = command(&engine)
        app.perform { try commit(events) }
    }

    private func commit(_ events: [SessionEvent]) throws {
        guard !events.isEmpty else { return }
        try app.repository.append(events)       // persisted first
        app.watch?.send(SessionSyncBatch(session: session, events: events))
        refreshDraft()
        rescheduleRestAlerts()
        if state.status == .finished || state.status == .abandoned {
            LiveActivityController.end()
        } else {
            LiveActivityController.update(self)
        }
    }

    /// Prefill weight/reps when the current set changes: this session's previous set of the exercise,
    /// else the same set last time, else the trainer's target.
    private func refreshDraft() {
        guard let step = currentStep, step.ref != draftRef else { return }
        draftRef = step.ref
        let pe = step.ref.plannedExerciseID
        let earlierThisSession = (0..<step.ref.setIndex).reversed()
            .compactMap { state.result(for: SetRef(plannedExerciseID: pe, setIndex: $0)) }.first
        let last = previous(step.exerciseID).first?.sets
        let lastSame = last?.first { $0.setIndex == step.ref.setIndex && $0.status == .completed }?.result
            ?? last?.last { $0.status == .completed }?.result

        draftWeight = earlierThisSession?.weightKg ?? lastSame?.weightKg ?? step.plannedSet.targetWeightKg
        switch step.plannedSet.target {
        case .exact(let n): draftReps = n
        case .range(_, let hi): draftReps = lastSame?.reps.map { min($0, hi) } ?? hi
        case .duration(let r): draftDuration = r.maxSeconds; draftReps = nil
        case .failure(let hint): draftReps = lastSame?.reps ?? earlierThisSession?.reps; draftDuration = hint?.maxSeconds
        case .unspecified: draftReps = earlierThisSession?.reps ?? lastSame?.reps
        }
    }

    private func rescheduleRestAlerts() {
        restWatcher?.cancel()
        RestNotifier.cancel()
        let endsAt: Date
        if let rest = state.currentRest(now: now), let end = rest.endsAt {
            endsAt = end
            if settings.restEndNotifications {
                let next = currentStep.map { settings.displayName(plannedExercise($0.ref.plannedExerciseID), exercise($0.exerciseID)) } ?? ""
                RestNotifier.schedule(at: end, title: settings.t("Rest is over"), body: next)
            }
        } else if let activity = state.runningActivity(now: now), let end = activity.targetReachedAt {
            endsAt = end
            if settings.restEndNotifications {
                let title = currentStep?.activity?.title.resolved(settings.language) ?? ""
                RestNotifier.schedule(at: end, title: settings.t("Time is up"), body: title)
            }
        } else {
            return
        }
        let sound = settings.restSound
        restWatcher = Task { [weak self] in
            // 3-2-1 beeps, then the ring. Sleeps are absolute to the end time, so drift does not accumulate.
            for secondsLeft in [3.0, 2.0, 1.0] {
                let wait = endsAt.timeIntervalSinceNow - secondsLeft
                guard wait > -0.3 else { continue }
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled else { return }
                if sound { RestSound.beep() }
                self?.countdownTick += 1
            }
            let delay = endsAt.timeIntervalSinceNow
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, let self else { return }
            if sound { RestSound.ring() }
            self.restFinishedTick += 1
            LiveActivityController.update(self)
        }
    }
}

/// Local notification for rest end. iOS suspends the app in the background, so this is what alerts you.
enum RestNotifier {
    static let id = "rest-end"

    static func requestAuthorization() {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "skipNotificationPrompt") { return }   // simulator screenshots
        #endif
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    static func schedule(at date: Date, title: String, body: String) {
        let interval = date.timeIntervalSinceNow
        guard interval > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = UNNotificationSound(named: UNNotificationSoundName(RestSound.ringFileName))
        content.interruptionLevel = .active
        let request = UNNotificationRequest(identifier: id, content: content,
                                            trigger: UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false))
        UNUserNotificationCenter.current().add(request)
    }

    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [id])
    }
}

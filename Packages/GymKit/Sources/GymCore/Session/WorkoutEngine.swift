import Foundation
import GymDomain

/// Settings that affect how commands translate into events.
public struct WorkoutPreferences: Codable, Hashable, Sendable {
    public var autoStartRest: Bool
    public var restRangePolicy: RestRangePolicy
    /// Used when the plan does not specify a rest.
    public var fallbackRestSeconds: Int

    public init(autoStartRest: Bool = true, restRangePolicy: RestRangePolicy = .maximum, fallbackRestSeconds: Int = 60) {
        self.autoStartRest = autoStartRest
        self.restRangePolicy = restRangePolicy
        self.fallbackRestSeconds = fallbackRestSeconds
    }
}

/// Turns user commands into events and keeps the derived state up to date.
///
/// The engine never touches storage: callers persist `newEvents` returned from each command
/// (immediately, before updating UI) and feed remote events in through `merge(_:)`.
public struct WorkoutEngine: Sendable {
    public let sessionID: UUID
    public let deviceID: String
    public let day: PlanDay
    public var preferences: WorkoutPreferences
    public private(set) var events: [SessionEvent]
    public private(set) var state: SessionState
    private let clock: any WorkoutClock

    public init(sessionID: UUID, deviceID: String, day: PlanDay, events: [SessionEvent] = [],
                preferences: WorkoutPreferences = .init(), clock: any WorkoutClock) {
        self.sessionID = sessionID
        self.deviceID = deviceID
        self.day = day
        self.preferences = preferences
        self.events = events
        self.clock = clock
        self.state = SessionState(day: day, events: events)
    }

    public var now: EventTimestamp { clock.now() }

    // MARK: Commands (each returns the events it appended, for persistence)

    @discardableResult
    public mutating func start() -> [SessionEvent] {
        guard events.isEmpty else { return [] }
        return emit([.started])
    }

    /// Log the current set (or `ref`) and, if enabled, start the rest that follows it.
    @discardableResult
    public mutating func completeSet(_ result: SetResult, ref: SetRef? = nil) -> [SessionEvent] {
        guard isRunning, let ref = ref ?? state.currentStep?.ref else { return [] }
        var kinds: [SessionEventKind] = [.setLogged(ref, result)]
        if preferences.autoStartRest, !isLastPendingSet(ref) {
            let seconds = state.sequence.restSeconds(after: ref, policy: preferences.restRangePolicy) ?? preferences.fallbackRestSeconds
            if seconds > 0 { kinds.append(.restStarted(plannedSeconds: seconds, after: ref)) }
        }
        return emit(kinds)
    }

    /// Correct an already-logged set (e.g. typo in weight). Does not start a rest.
    @discardableResult
    public mutating func editSet(_ ref: SetRef, result: SetResult) -> [SessionEvent] {
        emit([.setLogged(ref, result)])
    }

    @discardableResult
    public mutating func clearSet(_ ref: SetRef) -> [SessionEvent] { emit([.setCleared(ref)]) }

    @discardableResult
    public mutating func skipSet(_ ref: SetRef) -> [SessionEvent] { emit([.setSkipped(ref)]) }

    /// Start the timer of the current step (warm-up/cardio, or a timed set like a plank).
    @discardableResult
    public mutating func startTimer() -> [SessionEvent] {
        guard isRunning, let step = state.currentStep, state.activityStarts[step.ref] == nil else { return [] }
        return emit([.activityStarted(step.ref)])
    }

    /// Finish the current timed step whenever you are done (early or late): records the elapsed seconds
    /// (and optional weight), then starts the rest that follows.
    @discardableResult
    public mutating func completeTimer(weightKg: Double? = nil) -> [SessionEvent] {
        guard isRunning, let step = state.currentStep else { return [] }
        let seconds = state.runningActivity(now: clock.now()).map { Int($0.elapsedSeconds.rounded()) }
        return completeSet(SetResult(weightKg: weightKg, durationSeconds: seconds), ref: step.ref)
    }

    @discardableResult
    public mutating func startRest(seconds: Int? = nil) -> [SessionEvent] {
        guard isRunning else { return [] }
        let s = seconds ?? preferences.fallbackRestSeconds
        return emit([.restStarted(plannedSeconds: s, after: nil)])
    }

    @discardableResult
    public mutating func extendRest(by seconds: Int) -> [SessionEvent] {
        guard isRunning else { return [] }
        return emit([.restExtended(seconds: seconds)])
    }

    @discardableResult
    public mutating func skipRest() -> [SessionEvent] {
        guard state.currentRest(now: now) != nil else { return [] }
        return emit([.restEnded(.skipped)])
    }

    @discardableResult
    public mutating func skipExercise(_ plannedExerciseID: UUID? = nil) -> [SessionEvent] {
        guard let id = plannedExerciseID ?? state.currentStep?.ref.plannedExerciseID else { return [] }
        return emit([.exerciseSkipped(plannedExerciseID: id)])
    }

    @discardableResult
    public mutating func unskipExercise(_ plannedExerciseID: UUID) -> [SessionEvent] {
        emit([.exerciseUnskipped(plannedExerciseID: plannedExerciseID)])
    }

    @discardableResult
    public mutating func focus(_ plannedExerciseID: UUID) -> [SessionEvent] {
        emit([.focused(plannedExerciseID: plannedExerciseID)])
    }

    @discardableResult
    public mutating func pause() -> [SessionEvent] {
        guard state.status == .active else { return [] }
        return emit([.paused])
    }

    @discardableResult
    public mutating func resume() -> [SessionEvent] {
        guard state.status == .paused else { return [] }
        return emit([.resumed])
    }

    @discardableResult
    public mutating func addNote(_ text: String) -> [SessionEvent] { emit([.noteAdded(text)]) }

    @discardableResult
    public mutating func finish() -> [SessionEvent] {
        guard isRunning || state.status == .paused else { return [] }
        return emit([.finished])
    }

    @discardableResult
    public mutating func abandon() -> [SessionEvent] {
        guard isRunning || state.status == .paused else { return [] }
        return emit([.abandoned])
    }

    // MARK: Sync

    /// Merge events from another device (or storage). Duplicates are ignored. Returns the ones that were new.
    @discardableResult
    public mutating func merge(_ incoming: [SessionEvent]) -> [SessionEvent] {
        let known = Set(events.map(\.id))
        let fresh = incoming.filter { $0.sessionID == sessionID && !known.contains($0.id) }
        guard !fresh.isEmpty else { return [] }
        events += fresh
        state = SessionState(day: day, events: events)
        return fresh
    }

    // MARK: Private

    private var isRunning: Bool { state.status == .active }

    private func isLastPendingSet(_ ref: SetRef) -> Bool {
        !state.sequence.steps.contains { $0.ref != ref && !state.isDone($0.ref) }
    }

    private mutating func emit(_ kinds: [SessionEventKind]) -> [SessionEvent] {
        let ts = clock.now()
        var lamport = state.maxLamport
        let new = kinds.map { kind -> SessionEvent in
            lamport += 1
            return SessionEvent(sessionID: sessionID, deviceID: deviceID, lamport: lamport, timestamp: ts, kind: kind)
        }
        events += new
        state = SessionState(day: day, events: events)
        return new
    }
}

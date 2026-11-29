import Foundation
import GymDomain

/// The state of a workout, derived purely from its plan snapshot and event log.
///
/// Build it with `SessionState(day:events:)`. Every device that has the same events computes the same
/// state, regardless of the order in which events arrived.
public struct SessionState: Sendable {
    public struct Entry: Hashable, Sendable {
        public enum Status: Hashable, Sendable { case completed(SetResult), skipped }
        public var status: Status
        public var at: EventTimestamp
    }

    public struct Pause: Hashable, Sendable {
        public var start: EventTimestamp
        public var end: EventTimestamp?
    }

    public struct Rest: Hashable, Sendable {
        public var start: EventTimestamp
        public var plannedSeconds: Int
        public var extensionSeconds: Int
        public var explicitEnd: EventTimestamp?
        public var after: SetRef?
        public var totalPlannedSeconds: Int { plannedSeconds + extensionSeconds }
    }

    public let day: PlanDay
    public let sequence: WorkoutSequence
    public private(set) var status: SessionStatus = .active
    public private(set) var start: EventTimestamp?
    public private(set) var end: EventTimestamp?
    public private(set) var entries: [SetRef: Entry] = [:]
    public private(set) var skippedExercises: Set<UUID> = []
    public private(set) var focusedExerciseID: UUID?
    public private(set) var pauses: [Pause] = []
    public private(set) var rests: [Rest] = []
    public private(set) var notes: [String] = []
    /// When each warm-up / cardio step's timer was started.
    public private(set) var activityStarts: [SetRef: EventTimestamp] = [:]
    public private(set) var maxLamport: Int = 0
    public private(set) var eventIDs: Set<UUID> = []

    public init(day: PlanDay, events: [SessionEvent] = []) {
        self.day = day
        self.sequence = WorkoutSequence(day: day)
        // Deduplicate by id, then apply in canonical order.
        var unique: [UUID: SessionEvent] = [:]
        for e in events { unique[e.id] = e }
        for e in unique.values.sorted(by: SessionEvent.canonicalOrder) { apply(e) }
    }

    // MARK: - Reducer

    private mutating func apply(_ event: SessionEvent) {
        guard eventIDs.insert(event.id).inserted else { return }
        maxLamport = max(maxLamport, event.lamport)
        let ts = event.timestamp
        if start == nil { start = ts }   // first event anchors the timeline even if `.started` arrives late

        switch event.kind {
        case .started:
            break
        case .setLogged(let ref, let result):
            closeOpenRest(at: ts)
            entries[ref] = Entry(status: .completed(result), at: ts)
        case .setCleared(let ref):
            entries[ref] = nil
        case .setSkipped(let ref):
            entries[ref] = Entry(status: .skipped, at: ts)
        case .exerciseSkipped(let id):
            skippedExercises.insert(id)
            if focusedExerciseID == id { focusedExerciseID = nil }
        case .exerciseUnskipped(let id):
            skippedExercises.remove(id)
        case .focused(let id):
            focusedExerciseID = id
        case .activityStarted(let ref):
            closeOpenRest(at: ts)
            if activityStarts[ref] == nil { activityStarts[ref] = ts }
        case .restStarted(let seconds, let after):
            closeOpenRest(at: ts)
            rests.append(Rest(start: ts, plannedSeconds: max(0, seconds), extensionSeconds: 0, explicitEnd: nil, after: after))
        case .restExtended(let seconds):
            if let i = openRestIndex(at: ts) {
                rests[i].extensionSeconds += seconds
            } else {
                // Timer already ran out: "+30" starts a fresh short rest from now.
                rests.append(Rest(start: ts, plannedSeconds: max(0, seconds), extensionSeconds: 0, explicitEnd: nil, after: nil))
            }
        case .restEnded:
            closeOpenRest(at: ts)
        case .paused:
            if status == .active, pauses.last.map({ $0.end != nil }) ?? true {
                pauses.append(Pause(start: ts, end: nil))
                status = .paused
            }
        case .resumed:
            if status == .paused, let last = pauses.indices.last, pauses[last].end == nil {
                pauses[last].end = ts
                status = .active
            }
        case .noteAdded(let text):
            notes.append(text)
        case .finished, .abandoned:
            guard status == .active || status == .paused else { break }
            if let last = pauses.indices.last, pauses[last].end == nil { pauses[last].end = ts }
            closeOpenRest(at: ts)
            end = ts
            status = (event.kind == .finished) ? .finished : .abandoned
        }
    }

    private func openRestIndex(at ts: EventTimestamp) -> Int? {
        guard let i = rests.indices.last, rests[i].explicitEnd == nil else { return nil }
        let t = time(ts)
        return t < restExpiry(rests[i]) ? i : nil
    }

    private mutating func closeOpenRest(at ts: EventTimestamp) {
        guard let i = rests.indices.last, rests[i].explicitEnd == nil else { return }
        rests[i].explicitEnd = ts
    }

    // MARK: - Timeline (seconds since session start)

    /// Seconds since the session's first event.
    public func time(_ ts: EventTimestamp) -> TimeInterval {
        guard let start else { return 0 }
        return start.seconds(to: ts)
    }

    private func pauseIntervals(until t: TimeInterval) -> [(TimeInterval, TimeInterval)] {
        pauses.map { p in (time(p.start), p.end.map(time) ?? t) }
    }

    /// Unpaused seconds in [a, b].
    private func activeSeconds(from a: TimeInterval, to b: TimeInterval) -> TimeInterval {
        guard b > a else { return 0 }
        var paused: TimeInterval = 0
        for (ps, pe) in pauseIntervals(until: b) {
            let lo = max(a, ps), hi = min(b, pe)
            if hi > lo { paused += hi - lo }
        }
        return (b - a) - paused
    }

    /// The timeline point at which `rest` has consumed its planned (active) seconds. `.infinity` while paused indefinitely.
    func restExpiry(_ rest: Rest) -> TimeInterval {
        var t = time(rest.start)
        var remaining = TimeInterval(rest.totalPlannedSeconds)
        for p in pauses.sorted(by: { time($0.start) < time($1.start) }) {
            let ps = time(p.start)
            let pe = p.end.map(time)
            if let pe, pe <= t { continue }
            if ps >= t + remaining { break }
            remaining -= max(0, ps - t)
            guard let pe else { return .infinity }
            t = max(t, pe)
        }
        return t + remaining
    }

    private func effectiveEnd(of rest: Rest, now t: TimeInterval) -> TimeInterval {
        var e = min(restExpiry(rest), t)
        if let x = rest.explicitEnd { e = min(e, time(x)) }
        if let end { e = min(e, time(end)) }
        return max(e, time(rest.start))
    }

    // MARK: - Durations

    private func clampedNow(_ now: EventTimestamp) -> TimeInterval {
        let t = time(now)
        if let end { return min(t, time(end)) }
        return t
    }

    /// Workout time excluding pauses.
    public func totalSeconds(now: EventTimestamp) -> TimeInterval {
        guard start != nil else { return 0 }
        return activeSeconds(from: 0, to: max(0, clampedNow(now)))
    }

    /// Time spent in rest timers (excluding pauses; a rest ends when its timer runs out, is skipped, or a set is logged).
    public func restSeconds(now: EventTimestamp) -> TimeInterval {
        let t = clampedNow(now)
        return rests.reduce(0) { acc, r in
            acc + activeSeconds(from: time(r.start), to: effectiveEnd(of: r, now: t))
        }
    }

    /// Time spent in warm-up / cardio activities (from Start until Done, Skip, or the end of the workout).
    /// Timed strength sets (plank…) are work, not counted here.
    public func activitySeconds(now: EventTimestamp) -> TimeInterval {
        let t = clampedNow(now)
        return activityStarts.reduce(0) { acc, item in
            let (ref, start) = item
            guard sequence.step(for: ref)?.isActivity == true else { return acc }
            var e = t
            if let done = entries[ref] { e = min(e, time(done.at)) }
            return acc + activeSeconds(from: time(start), to: max(time(start), e))
        }
    }

    /// Total minus rest and warm-up/cardio: time spent on strength sets.
    public func workSeconds(now: EventTimestamp) -> TimeInterval {
        max(0, totalSeconds(now: now) - restSeconds(now: now) - activitySeconds(now: now))
    }

    public struct ActivityStatus: Hashable, Sendable {
        public var elapsedSeconds: TimeInterval
        public var targetSeconds: Int?
        public var isPaused: Bool
        /// Wall-clock moment the target time is reached (for notifications). nil when paused, untimed or already reached.
        public var targetReachedAt: Date?
        public var remainingSeconds: TimeInterval? { targetSeconds.map { max(0, TimeInterval($0) - elapsedSeconds) } }
    }

    /// The running timer of the current step (warm-up/cardio, or a timed set such as a plank), if started and not done.
    public func runningActivity(now: EventTimestamp) -> ActivityStatus? {
        guard status == .active || status == .paused, let step = currentStep,
              let start = activityStarts[step.ref], entries[step.ref] == nil else { return nil }
        let elapsed = activeSeconds(from: time(start), to: max(time(start), time(now)))
        let target = step.plannedSet.target.timerTargetSeconds
        let paused = status == .paused
        let reachedAt = target.flatMap { tg -> Date? in
            let left = TimeInterval(tg) - elapsed
            return (paused || left <= 0) ? nil : now.wall.addingTimeInterval(left)
        }
        return ActivityStatus(elapsedSeconds: elapsed, targetSeconds: target, isPaused: paused, targetReachedAt: reachedAt)
    }

    public func pausedSeconds(now: EventTimestamp) -> TimeInterval {
        guard start != nil else { return 0 }
        let t = clampedNow(now)
        return t - activeSeconds(from: 0, to: t)
    }

    // MARK: - Current rest

    public struct RestStatus: Hashable, Sendable {
        public var remainingSeconds: TimeInterval
        public var totalSeconds: Int
        public var isPaused: Bool
        /// Wall-clock end, for notifications and Live Activity. nil while paused.
        public var endsAt: Date?
    }

    /// The running rest timer, or nil when not resting.
    public func currentRest(now: EventTimestamp) -> RestStatus? {
        guard status == .active || status == .paused, let rest = rests.last, rest.explicitEnd == nil else { return nil }
        let t = time(now)
        let expiry = restExpiry(rest)
        guard t < expiry else { return nil }
        let remaining = TimeInterval(rest.totalPlannedSeconds) - activeSeconds(from: time(rest.start), to: t)
        let paused = status == .paused
        return RestStatus(
            remainingSeconds: max(0, remaining),
            totalSeconds: rest.totalPlannedSeconds,
            isPaused: paused,
            endsAt: paused ? nil : now.wall.addingTimeInterval(max(0, remaining))
        )
    }

    // MARK: - Progress & navigation

    public func isDone(_ ref: SetRef) -> Bool {
        entries[ref] != nil || skippedExercises.contains(ref.plannedExerciseID)
    }

    public func result(for ref: SetRef) -> SetResult? {
        if case .completed(let r)? = entries[ref]?.status { return r }
        return nil
    }

    /// The set to do now: first pending set of the focused exercise's block, else first pending set overall.
    public var currentStep: WorkoutSequence.Step? {
        if let focus = focusedExerciseID, let block = sequence.block(containing: focus) {
            let inBlock = sequence.steps.filter { $0.blockID == block.id && !isDone($0.ref) }
            // Prefer the focused exercise itself (relevant for supersets), else its block.
            if let s = inBlock.first(where: { $0.ref.plannedExerciseID == focus }) ?? inBlock.first { return s }
        }
        return sequence.steps.first { !isDone($0.ref) }
    }

    /// The next *different* exercise after the current set (for supersets this is the partner exercise).
    public var nextStep: WorkoutSequence.Step? {
        guard let current = currentStep else { return nil }
        let pending = sequence.steps.filter { !isDone($0.ref) && $0.ref != current.ref }
        let startIndex = sequence.steps.firstIndex { $0.ref == current.ref } ?? 0
        let after = pending.filter { (sequence.steps.firstIndex(of: $0) ?? 0) > startIndex }
        return (after + pending).first { $0.ref.plannedExerciseID != current.ref.plannedExerciseID }
    }

    public struct Progress: Hashable, Sendable {
        public var exercisesTotal: Int
        public var exercisesCompleted: Int
        public var exercisesSkipped: Int
        public var setsTotal: Int
        public var setsCompleted: Int
        public var setsSkipped: Int
        public var exercisesRemaining: Int { exercisesTotal - exercisesCompleted - exercisesSkipped }
        public var fraction: Double { setsTotal == 0 ? 0 : Double(setsCompleted + setsSkipped) / Double(setsTotal) }
    }

    public var progress: Progress {
        let ids = sequence.plannedExerciseIDs
        var completed = 0, skipped = 0
        for id in ids {
            if skippedExercises.contains(id) { skipped += 1; continue }
            let steps = sequence.setSteps.filter { $0.ref.plannedExerciseID == id }
            if steps.allSatisfy({ isDone($0.ref) }) { completed += 1 }
        }
        var setsDone = 0, setsSkipped = 0
        for step in sequence.setSteps {
            if skippedExercises.contains(step.ref.plannedExerciseID) { setsSkipped += 1; continue }
            switch entries[step.ref]?.status {
            case .completed?: setsDone += 1
            case .skipped?: setsSkipped += 1
            case nil: break
            }
        }
        return Progress(exercisesTotal: ids.count, exercisesCompleted: completed, exercisesSkipped: skipped,
                        setsTotal: sequence.setSteps.count, setsCompleted: setsDone, setsSkipped: setsSkipped)
    }

    /// Materialise history rows for a finished session.
    public func setLogs(sessionID: UUID) -> [SetLog] {
        sequence.steps.compactMap { step in
            let ts: EventTimestamp
            let status: SetLog.Status
            let result: SetResult
            if let entry = entries[step.ref] {
                ts = entry.at
                switch entry.status {
                case .completed(let r): status = .completed; result = r
                case .skipped: status = .skipped; result = SetResult()
                }
            } else if skippedExercises.contains(step.ref.plannedExerciseID), let end {
                ts = end; status = .skipped; result = SetResult()
            } else {
                return nil
            }
            return SetLog(sessionID: sessionID, exerciseID: step.exerciseID, plannedExerciseID: step.ref.plannedExerciseID,
                          setIndex: step.ref.setIndex, kind: step.plannedSet.kind, target: step.plannedSet.target,
                          result: result, status: status, completedAt: ts.wall)
        }
    }
}

import Foundation

/// A point in time recorded with both wall-clock and monotonic information.
///
/// Within one boot, durations use `uptime` (monotonic, keeps counting during sleep), which is immune
/// to manual clock changes. Across a reboot (different `bootID`) the wall clock is the only option.
public struct EventTimestamp: Codable, Hashable, Sendable {
    public var wall: Date
    public var bootID: String?
    public var uptime: TimeInterval?

    public init(wall: Date, bootID: String? = nil, uptime: TimeInterval? = nil) {
        self.wall = wall
        self.bootID = bootID
        self.uptime = uptime
    }

    /// Seconds from `self` to `other` (negative if `other` is earlier).
    public func seconds(to other: EventTimestamp) -> TimeInterval {
        if let a = bootID, let b = other.bootID, a == b, let ua = uptime, let ub = other.uptime {
            return ub - ua
        }
        return other.wall.timeIntervalSince(wall)
    }
}

/// Identifies one prescribed set inside a session's plan snapshot.
public struct SetRef: Codable, Hashable, Sendable {
    public var plannedExerciseID: UUID
    public var setIndex: Int

    public init(plannedExerciseID: UUID, setIndex: Int) {
        self.plannedExerciseID = plannedExerciseID
        self.setIndex = setIndex
    }
}

/// What actually happened in a set. All fields optional: you may log reps without weight, etc.
public struct SetResult: Codable, Hashable, Sendable {
    public var reps: Int?
    public var weightKg: Double?
    public var durationSeconds: Int?
    public var note: String?

    public init(reps: Int? = nil, weightKg: Double? = nil, durationSeconds: Int? = nil, note: String? = nil) {
        self.reps = reps
        self.weightKg = weightKg
        self.durationSeconds = durationSeconds
        self.note = note
    }
}

public enum RestEndReason: String, Codable, Sendable {
    case skipped
}

public enum DeviceKind: String, Codable, Sendable {
    case phone, watch
}

/// Every user action during a workout, as an immutable fact. Session state is a pure fold over these.
public enum SessionEventKind: Codable, Hashable, Sendable {
    case started
    /// Logging the same set again replaces the earlier result (last writer wins).
    case setLogged(SetRef, SetResult)
    /// Undo a logged or skipped set.
    case setCleared(SetRef)
    case setSkipped(SetRef)
    case exerciseSkipped(plannedExerciseID: UUID)
    case exerciseUnskipped(plannedExerciseID: UUID)
    /// Manual navigation; persisted so recovery reopens on the same exercise.
    case focused(plannedExerciseID: UUID)
    /// Starts the timer of a warm-up / cardio activity step (completed with `.setLogged`).
    case activityStarted(SetRef)
    case restStarted(plannedSeconds: Int, after: SetRef?)
    case restExtended(seconds: Int)
    case restEnded(RestEndReason)
    case paused
    case resumed
    case noteAdded(String)
    case finished
    case abandoned
}

public struct SessionEvent: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var sessionID: UUID
    public var deviceID: String
    /// Lamport clock: max(seen) + 1 on the emitting device. Primary ordering key across devices.
    public var lamport: Int
    public var timestamp: EventTimestamp
    public var kind: SessionEventKind

    public init(id: UUID = UUID(), sessionID: UUID, deviceID: String, lamport: Int, timestamp: EventTimestamp, kind: SessionEventKind) {
        self.id = id
        self.sessionID = sessionID
        self.deviceID = deviceID
        self.lamport = lamport
        self.timestamp = timestamp
        self.kind = kind
    }

    /// Deterministic total order used by every device, so all devices converge on the same state.
    public static func canonicalOrder(_ a: SessionEvent, _ b: SessionEvent) -> Bool {
        if a.lamport != b.lamport { return a.lamport < b.lamport }
        if a.timestamp.wall != b.timestamp.wall { return a.timestamp.wall < b.timestamp.wall }
        if a.deviceID != b.deviceID { return a.deviceID < b.deviceID }
        return a.id.uuidString < b.id.uuidString
    }
}

public enum SessionStatus: String, Codable, Sendable {
    case active, paused, finished, abandoned
}

/// Header for a workout. The plan day is frozen at start, so later plan edits never rewrite history.
public struct WorkoutSession: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var planID: UUID?
    public var planDayID: UUID?
    public var planTitle: String
    public var daySnapshot: PlanDay
    public var startedAt: Date
    public var endedAt: Date?
    public var status: SessionStatus
    public var originDevice: DeviceKind

    public init(
        id: UUID = UUID(),
        planID: UUID?,
        planDayID: UUID?,
        planTitle: String,
        daySnapshot: PlanDay,
        startedAt: Date,
        endedAt: Date? = nil,
        status: SessionStatus = .active,
        originDevice: DeviceKind
    ) {
        self.id = id
        self.planID = planID
        self.planDayID = planDayID
        self.planTitle = planTitle
        self.daySnapshot = daySnapshot
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.status = status
        self.originDevice = originDevice
    }
}

/// A completed or skipped set, as stored in history.
public struct SetLog: Codable, Hashable, Sendable, Identifiable {
    public enum Status: String, Codable, Sendable { case completed, skipped }

    public var id: UUID
    public var sessionID: UUID
    public var exerciseID: UUID
    public var plannedExerciseID: UUID
    public var setIndex: Int
    public var kind: SetKind
    public var target: RepTarget
    public var result: SetResult
    public var status: Status
    public var completedAt: Date

    public init(
        id: UUID = UUID(),
        sessionID: UUID,
        exerciseID: UUID,
        plannedExerciseID: UUID,
        setIndex: Int,
        kind: SetKind,
        target: RepTarget,
        result: SetResult,
        status: Status,
        completedAt: Date
    ) {
        self.id = id
        self.sessionID = sessionID
        self.exerciseID = exerciseID
        self.plannedExerciseID = plannedExerciseID
        self.setIndex = setIndex
        self.kind = kind
        self.target = target
        self.result = result
        self.status = status
        self.completedAt = completedAt
    }
}

public struct BodyWeightEntry: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var measuredAt: Date
    public var kilograms: Double
    public var note: String

    public init(id: UUID = UUID(), measuredAt: Date, kilograms: Double, note: String = "") {
        self.id = id
        self.measuredAt = measuredAt
        self.kilograms = kilograms
        self.note = note
    }
}

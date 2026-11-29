import Foundation

/// An inclusive range of seconds, e.g. a "30–40 s" hold or a "45–60 s" rest.
public struct DurationRange: Codable, Hashable, Sendable {
    public var minSeconds: Int
    public var maxSeconds: Int

    public init(minSeconds: Int, maxSeconds: Int) {
        precondition(minSeconds >= 0 && maxSeconds >= minSeconds, "invalid DurationRange")
        self.minSeconds = minSeconds
        self.maxSeconds = maxSeconds
    }

    public init(seconds: Int) { self.init(minSeconds: seconds, maxSeconds: seconds) }

    public var isExact: Bool { minSeconds == maxSeconds }
    public var midpointSeconds: Int { (minSeconds + maxSeconds) / 2 }
}

/// What the trainer prescribed for the repetitions of one set.
///
/// `.unspecified` is deliberate: when a plan does not say (or a PDF could not be read),
/// the app shows "—" and asks. It never invents a number.
public enum RepTarget: Codable, Hashable, Sendable {
    case exact(Int)                          // 12
    case range(Int, Int)                     // 12–15
    case failure(hint: DurationRange?)       // "to (relative) failure", optionally "30–40 s"
    case duration(DurationRange)             // "30 s" / "10–15 s hold"
    case unspecified                         // "؟", or missing in the source

    /// Lower rep bound used to judge "missed target"; nil when the target is not rep-based.
    public var minimumReps: Int? {
        switch self {
        case .exact(let n): n
        case .range(let lo, _): lo
        default: nil
        }
    }

    /// Upper rep bound used to judge "hit the top of the range"; nil when not rep-based.
    public var maximumReps: Int? {
        switch self {
        case .exact(let n): n
        case .range(_, let hi): hi
        default: nil
        }
    }

    public var isTimeBased: Bool {
        if case .duration = self { return true }
        return false
    }

    /// Seconds a Start/Done timer counts down from: the duration, or the time hint of "to failure (30–40 s)".
    /// nil → the timer counts up.
    public var timerTargetSeconds: Int? {
        switch self {
        case .duration(let r): r.maxSeconds
        case .failure(let hint): hint?.maxSeconds
        default: nil
        }
    }
}

/// Rest prescribed after a set (or after a superset round).
public enum RestPrescription: Codable, Hashable, Sendable {
    case range(DurationRange)   // exact rests are ranges with min == max
    case none                   // trainer explicitly says no rest
    case unspecified            // not stated / ambiguous (e.g. merged PDF cell)

    public static func seconds(_ s: Int) -> RestPrescription { .range(DurationRange(seconds: s)) }
}

/// Which end of a rest range the timer uses. The trainer's range is always displayed regardless.
public enum RestRangePolicy: String, Codable, Sendable, CaseIterable {
    case minimum, midpoint, maximum

    public func seconds(for range: DurationRange) -> Int {
        switch self {
        case .minimum: range.minSeconds
        case .midpoint: range.midpointSeconds
        case .maximum: range.maxSeconds
        }
    }
}

/// Time under tension, written by trainers as eccentric-pause-concentric, e.g. "1-0-2".
public struct Tempo: Codable, Hashable, Sendable, CustomStringConvertible {
    public var eccentric: Int
    public var pause: Int
    public var concentric: Int

    public init(eccentric: Int, pause: Int, concentric: Int) {
        self.eccentric = eccentric
        self.pause = pause
        self.concentric = concentric
    }

    /// Parses "1-0-2" (also accepts Persian/Arabic digits and en/em dashes after normalisation upstream).
    public init?(_ text: String) {
        let parts = text.split(whereSeparator: { "-–—".contains($0) })
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard parts.count == 3, let e = Int(parts[0]), let p = Int(parts[1]), let c = Int(parts[2]) else {
            return nil
        }
        self.init(eccentric: e, pause: p, concentric: c)
    }

    public var description: String { "\(eccentric)-\(pause)-\(concentric)" }
}

public enum SetKind: String, Codable, Hashable, Sendable, CaseIterable {
    case warmup, working, drop, failure
}

/// One prescribed set. Values come from the trainer and are never modified by the app.
public struct PlannedSet: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var kind: SetKind
    public var target: RepTarget
    public var targetWeightKg: Double?
    /// Rest after this set. For supersets the rest of the *last* exercise in the round applies.
    public var restAfter: RestPrescription

    public init(
        id: UUID = UUID(),
        kind: SetKind = .working,
        target: RepTarget,
        targetWeightKg: Double? = nil,
        restAfter: RestPrescription = .unspecified
    ) {
        self.id = id
        self.kind = kind
        self.target = target
        self.targetWeightKg = targetWeightKg
        self.restAfter = restAfter
    }
}

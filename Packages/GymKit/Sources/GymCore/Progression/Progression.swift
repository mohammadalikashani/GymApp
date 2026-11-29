import Foundation
import GymDomain

/// One past session's sets for an exercise ("Previous workout: 12 kg × 12 …").
public struct PastPerformance: Hashable, Sendable {
    public var sessionID: UUID
    public var date: Date
    public var sets: [SetLog]
}

public enum PerformanceHistory {
    /// The most recent `limit` sessions in which `exerciseID` had at least one completed set, newest first.
    public static func recent(_ logs: [SetLog], exerciseID: UUID, excludingSession: UUID? = nil, limit: Int = 2) -> [PastPerformance] {
        let relevant = logs.filter { $0.exerciseID == exerciseID && $0.sessionID != excludingSession }
        let bySession = Dictionary(grouping: relevant, by: \.sessionID)
        return bySession.compactMap { id, sets -> PastPerformance? in
            guard sets.contains(where: { $0.status == .completed }) else { return nil }
            let sorted = sets.sorted { ($0.setIndex, $0.completedAt) < ($1.setIndex, $1.completedAt) }
            return PastPerformance(sessionID: id, date: sets.map(\.completedAt).max()!, sets: sorted)
        }
        .sorted { $0.date > $1.date }
        .prefix(limit)
        .map { $0 }
    }
}

/// User-configurable overload rule. Suggestions are advisory only; the trainer's plan is never modified.
public struct OverloadRule: Codable, Hashable, Sendable {
    public var enabled: Bool
    /// Weight step per equipment type, kg.
    public var incrementKg: [Equipment: Double]
    public var defaultIncrementKg: Double

    public init(enabled: Bool = true,
                incrementKg: [Equipment: Double] = [.dumbbell: 1, .machine: 2.5, .cable: 2.5, .barbell: 2.5, .smithMachine: 2.5, .plate: 5],
                defaultIncrementKg: Double = 2.5) {
        self.enabled = enabled
        self.incrementKg = incrementKg
        self.defaultIncrementKg = defaultIncrementKg
    }

    public func increment(for equipment: [Equipment]) -> Double {
        equipment.lazy.compactMap { incrementKg[$0] }.first ?? defaultIncrementKg
    }
}

public enum OverloadSuggestion: Hashable, Sendable {
    /// Every working set reached the top of its rep target: try a little more.
    case increase(fromKg: Double, toKg: Double)
    /// Some sets fell short of the target: stay at this weight.
    case keep(kg: Double)
    /// Not enough information (no weight logged, time-based/unspecified targets, rule disabled).
    case none
}

public enum Progression {
    public static func suggestion(lastSession: PastPerformance?, equipment: [Equipment], rule: OverloadRule) -> OverloadSuggestion {
        guard rule.enabled, let last = lastSession else { return .none }
        let working = last.sets.filter { $0.kind == .working || $0.kind == .drop || $0.kind == .failure }
        let completed = working.filter { $0.status == .completed }
        let weights = completed.compactMap(\.result.weightKg).filter { $0 > 0 }
        guard let topWeight = weights.max() else { return .none }

        // Only rep-based targets can be judged.
        let judged = working.filter { $0.target.maximumReps != nil }
        guard !judged.isEmpty else { return .keep(kg: topWeight) }

        let skippedAny = judged.contains { $0.status == .skipped }
        let missedAny = judged.contains { log in
            guard let reps = log.result.reps, let lo = log.target.minimumReps else { return true }
            return reps < lo
        }
        let allAtTop = judged.allSatisfy { log in
            guard log.status == .completed, let reps = log.result.reps, let hi = log.target.maximumReps else { return false }
            return reps >= hi
        }
        if allAtTop && !skippedAny && !missedAny {
            return .increase(fromKg: topWeight, toKg: topWeight + rule.increment(for: equipment))
        }
        return .keep(kg: topWeight)
    }
}

// MARK: - Personal records

public enum RecordKind: String, Codable, Hashable, Sendable, CaseIterable {
    case maxWeight          // heaviest completed set
    case estimatedOneRepMax // Epley: w × (1 + reps/30)
    case bestSetVolume      // w × reps in one set
    case maxReps            // most reps in one set (any weight, incl. bodyweight)
    case longestDuration    // timed holds
}

public struct PersonalRecord: Hashable, Sendable {
    public var exerciseID: UUID
    public var kind: RecordKind
    public var value: Double
    public var setLogID: UUID
    public var achievedAt: Date
}

public enum PersonalRecords {
    public static func epley(weightKg: Double, reps: Int) -> Double {
        reps <= 1 ? weightKg : weightKg * (1 + Double(reps) / 30)
    }

    static func value(_ kind: RecordKind, of log: SetLog) -> Double? {
        guard log.status == .completed else { return nil }
        let w = log.result.weightKg ?? 0, r = log.result.reps ?? 0
        switch kind {
        case .maxWeight: return w > 0 && r > 0 ? w : nil
        case .estimatedOneRepMax: return w > 0 && r > 0 ? epley(weightKg: w, reps: r) : nil
        case .bestSetVolume: return w > 0 && r > 0 ? w * Double(r) : nil
        case .maxReps: return r > 0 ? Double(r) : nil
        case .longestDuration: return log.result.durationSeconds.map(Double.init)
        }
    }

    /// Best value of each kind for one exercise. Ties keep the earliest achievement.
    public static func best(_ logs: [SetLog], exerciseID: UUID) -> [RecordKind: PersonalRecord] {
        var out: [RecordKind: PersonalRecord] = [:]
        for log in logs where log.exerciseID == exerciseID {
            for kind in RecordKind.allCases {
                guard let v = value(kind, of: log) else { continue }
                if let cur = out[kind], cur.value > v || (cur.value == v && cur.achievedAt <= log.completedAt) { continue }
                out[kind] = PersonalRecord(exerciseID: exerciseID, kind: kind, value: v, setLogID: log.id, achievedAt: log.completedAt)
            }
        }
        return out
    }

    /// Records set in `session` that beat everything in `history` (history must not include the session).
    public static func newRecords(session: [SetLog], history: [SetLog]) -> [PersonalRecord] {
        let exercises = Set(session.map(\.exerciseID))
        return exercises.flatMap { ex -> [PersonalRecord] in
            let before = best(history, exerciseID: ex)
            let now = best(session, exerciseID: ex)
            return now.values.filter { rec in
                guard let prev = before[rec.kind] else {
                    // The first session of an exercise is a baseline, not a record.
                    return history.contains { $0.exerciseID == ex }
                }
                return rec.value > prev.value
            }
        }
        .sorted { ($0.exerciseID.uuidString, $0.kind.rawValue) < ($1.exerciseID.uuidString, $1.kind.rawValue) }
    }
}

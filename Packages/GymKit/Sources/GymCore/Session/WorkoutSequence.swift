import Foundation
import GymDomain

/// The order in which sets of a plan day are performed.
///
/// Single blocks: all sets of the exercise back to back.
/// Supersets/circuits: round-robin, A1 B1 A2 B2 … (members with fewer sets drop out of later rounds).
/// Activity blocks (warm-up, cardio) have no tracked sets.
public struct WorkoutSequence: Sendable {
    public struct Step: Hashable, Sendable {
        public let ref: SetRef
        public let blockID: UUID
        public let exerciseID: UUID
        public let plannedSet: PlannedSet
        /// True when this set ends a superset/circuit round (or is a normal set) → rest follows.
        public let endsRound: Bool
    }

    public let steps: [Step]
    private let plannedByID: [UUID: (block: PlanBlock, exercise: PlannedExercise)]

    public init(day: PlanDay) {
        var steps: [Step] = []
        var planned: [UUID: (PlanBlock, PlannedExercise)] = [:]
        for block in day.blocks {
            for ex in block.exercises { planned[ex.id] = (block, ex) }
            switch block.kind {
            case .activity:
                continue
            case .single:
                for ex in block.exercises {
                    for (i, set) in ex.sets.enumerated() {
                        steps.append(Step(ref: SetRef(plannedExerciseID: ex.id, setIndex: i), blockID: block.id,
                                          exerciseID: ex.exerciseID, plannedSet: set, endsRound: true))
                    }
                }
            case .superset, .circuit:
                for round in 0..<block.rounds {
                    let members = block.exercises.filter { $0.sets.count > round }
                    for (m, ex) in members.enumerated() {
                        steps.append(Step(ref: SetRef(plannedExerciseID: ex.id, setIndex: round), blockID: block.id,
                                          exerciseID: ex.exerciseID, plannedSet: ex.sets[round],
                                          endsRound: m == members.count - 1))
                    }
                }
            }
        }
        self.steps = steps
        self.plannedByID = planned.mapValues { (block: $0.0, exercise: $0.1) }
    }

    public func plannedExercise(_ id: UUID) -> PlannedExercise? { plannedByID[id]?.exercise }
    public func block(containing plannedExerciseID: UUID) -> PlanBlock? { plannedByID[plannedExerciseID]?.block }
    public func step(for ref: SetRef) -> Step? { steps.first { $0.ref == ref } }

    /// All planned exercises in plan order (excluding activities).
    public var plannedExerciseIDs: [UUID] {
        var seen = Set<UUID>()
        return steps.compactMap { seen.insert($0.ref.plannedExerciseID).inserted ? $0.ref.plannedExerciseID : nil }
    }

    /// Rest after `ref` in seconds. 0 between superset members; nil when the plan doesn't specify it.
    public func restSeconds(after ref: SetRef, policy: RestRangePolicy) -> Int? {
        guard let step = step(for: ref) else { return nil }
        guard step.endsRound else { return 0 }
        switch step.plannedSet.restAfter {
        case .range(let r): return policy.seconds(for: r)
        case .none: return 0
        case .unspecified: return nil
        }
    }
}

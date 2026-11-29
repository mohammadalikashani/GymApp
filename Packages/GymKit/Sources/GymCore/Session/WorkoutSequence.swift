import Foundation
import GymDomain

/// The order in which a plan day is performed.
///
/// Single blocks: all sets of the exercise back to back.
/// Supersets/circuits: round-robin, A1 B1 A2 B2 … (members with fewer sets drop out of later rounds).
/// Activity blocks (warm-up, cardio, cool-down): one timed step, identified by `SetRef(plannedExerciseID: block.id, setIndex: 0)`.
public struct WorkoutSequence: Sendable {
    public struct Step: Hashable, Sendable {
        public let ref: SetRef
        public let blockID: UUID
        /// Library exercise (for activities: the linked exercise, or the block id when none).
        public let exerciseID: UUID
        public let plannedSet: PlannedSet
        /// True when this set ends a superset/circuit round (or is a normal set) → rest follows.
        public let endsRound: Bool
        /// Non-nil for warm-up / cardio steps.
        public let activity: Activity?

        public var isActivity: Bool { activity != nil }
    }

    public let steps: [Step]
    private let plannedByID: [UUID: (block: PlanBlock, exercise: PlannedExercise)]
    private let blocksByItemID: [UUID: PlanBlock]

    public init(day: PlanDay) {
        var steps: [Step] = []
        var planned: [UUID: (PlanBlock, PlannedExercise)] = [:]
        var blocks: [UUID: PlanBlock] = [:]
        for block in day.blocks {
            for ex in block.exercises { planned[ex.id] = (block, ex); blocks[ex.id] = block }
            switch block.kind {
            case .activity:
                guard let activity = block.activity else { continue }
                blocks[block.id] = block
                let set = PlannedSet(id: block.id, kind: .warmup,
                                     target: activity.duration.map { .duration($0) } ?? .unspecified,
                                     restAfter: activity.restAfter)
                steps.append(Step(ref: SetRef(plannedExerciseID: block.id, setIndex: 0), blockID: block.id,
                                  exerciseID: activity.linkedExerciseID ?? block.id, plannedSet: set,
                                  endsRound: true, activity: activity))
            case .single:
                for ex in block.exercises {
                    for (i, set) in ex.sets.enumerated() {
                        steps.append(Step(ref: SetRef(plannedExerciseID: ex.id, setIndex: i), blockID: block.id,
                                          exerciseID: ex.exerciseID, plannedSet: set, endsRound: true, activity: nil))
                    }
                }
            case .superset, .circuit:
                for round in 0..<block.rounds {
                    let members = block.exercises.filter { $0.sets.count > round }
                    for (m, ex) in members.enumerated() {
                        steps.append(Step(ref: SetRef(plannedExerciseID: ex.id, setIndex: round), blockID: block.id,
                                          exerciseID: ex.exerciseID, plannedSet: ex.sets[round],
                                          endsRound: m == members.count - 1, activity: nil))
                    }
                }
            }
        }
        self.steps = steps
        self.plannedByID = planned.mapValues { (block: $0.0, exercise: $0.1) }
        self.blocksByItemID = blocks
    }

    public func plannedExercise(_ id: UUID) -> PlannedExercise? { plannedByID[id]?.exercise }
    /// The block of a planned exercise, or of an activity step (by block id).
    public func block(containing itemID: UUID) -> PlanBlock? { blocksByItemID[itemID] }
    public func step(for ref: SetRef) -> Step? { steps.first { $0.ref == ref } }

    /// Strength steps only (activities excluded) — what "sets" means in progress counts.
    public var setSteps: [Step] { steps.filter { !$0.isActivity } }

    /// All planned exercises in plan order (activities excluded).
    public var plannedExerciseIDs: [UUID] {
        var seen = Set<UUID>()
        return setSteps.compactMap { seen.insert($0.ref.plannedExerciseID).inserted ? $0.ref.plannedExerciseID : nil }
    }

    /// Rest after `ref` in seconds. 0 between superset members; nil when the plan doesn't specify it.
    public func restSeconds(after ref: SetRef, policy: RestRangePolicy) -> Int? {
        guard let step = step(for: ref) else { return nil }
        guard step.endsRound else { return 0 }
        switch step.plannedSet.restAfter {
        case .range(let r): return policy.seconds(for: r)
        case .none: return 0
        case .unspecified: return step.isActivity ? 0 : nil   // no rest after a warm-up unless the trainer says so
        }
    }
}

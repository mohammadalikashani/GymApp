import Foundation

public enum PlanStatus: String, Codable, Sendable {
    case draft, active, archived
}

public struct WorkoutPlan: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var title: String
    public var trainerName: String?
    public var status: PlanStatus
    public var startDate: Date?
    public var endDate: Date?
    public var days: [PlanDay]
    public var notes: String
    public var sourcePDFMediaID: UUID?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        title: String,
        trainerName: String? = nil,
        status: PlanStatus = .draft,
        startDate: Date? = nil,
        endDate: Date? = nil,
        days: [PlanDay] = [],
        notes: String = "",
        sourcePDFMediaID: UUID? = nil,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.trainerName = trainerName
        self.status = status
        self.startDate = startDate
        self.endDate = endDate
        self.days = days
        self.notes = notes
        self.sourcePDFMediaID = sourcePDFMediaID
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// A training day. Plans are usually rotated (Day 1 → Day 5 → Day 1) rather than tied to weekdays.
public struct PlanDay: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var blocks: [PlanBlock]
    /// Shown on the workout start screen (e.g. injury cautions).
    public var notes: String
    /// Optional fixed weekdays (Calendar weekday numbers, 1 = Sunday). Empty = rotation.
    public var scheduledWeekdays: [Int]

    public init(id: UUID = UUID(), name: String, blocks: [PlanBlock] = [], notes: String = "", scheduledWeekdays: [Int] = []) {
        self.id = id
        self.name = name
        self.blocks = blocks
        self.notes = notes
        self.scheduledWeekdays = scheduledWeekdays
    }
}

public enum BlockKind: String, Codable, Hashable, Sendable {
    /// One exercise, sets done back to back.
    case single
    /// Two exercises alternated each round; rest after the round.
    case superset
    /// Three or more exercises alternated each round; rest after the round.
    case circuit
    /// Warm-up / cool-down / cardio described in free text (e.g. "10 min elliptical").
    case activity
}

/// A free-text activity such as a warm-up or cardio finisher.
public struct Activity: Codable, Hashable, Sendable {
    public var title: LocalizedText
    public var duration: DurationRange?
    public var linkedExerciseID: UUID?
    public var restAfter: RestPrescription

    public init(title: LocalizedText, duration: DurationRange? = nil, linkedExerciseID: UUID? = nil, restAfter: RestPrescription = .none) {
        self.title = title
        self.duration = duration
        self.linkedExerciseID = linkedExerciseID
        self.restAfter = restAfter
    }
}

public struct PlanBlock: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var kind: BlockKind
    /// Exercises in this block (empty for `.activity`).
    public var exercises: [PlannedExercise]
    /// Only for `.activity` blocks.
    public var activity: Activity?
    public var notes: String

    public init(id: UUID = UUID(), kind: BlockKind, exercises: [PlannedExercise] = [], activity: Activity? = nil, notes: String = "") {
        self.id = id
        self.kind = kind
        self.exercises = exercises
        self.activity = activity
        self.notes = notes
    }

    public static func single(_ exercise: PlannedExercise, notes: String = "") -> PlanBlock {
        PlanBlock(kind: .single, exercises: [exercise], notes: notes)
    }

    /// Number of rounds of a superset/circuit = the most sets any member has.
    public var rounds: Int { exercises.map(\.sets.count).max() ?? 0 }
}

/// An exercise as prescribed inside a day.
public struct PlannedExercise: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var exerciseID: UUID
    /// The name exactly as the trainer wrote it (e.g. "پرس بالاسینه دمبل (نیمکت ۴۵ درجه)"). Shown instead of the library name.
    public var title: String?
    public var sets: [PlannedSet]
    public var tempo: Tempo?
    public var notes: String
    public var substituteExerciseIDs: [UUID]

    public init(
        id: UUID = UUID(),
        exerciseID: UUID,
        title: String? = nil,
        sets: [PlannedSet],
        tempo: Tempo? = nil,
        notes: String = "",
        substituteExerciseIDs: [UUID] = []
    ) {
        self.id = id
        self.exerciseID = exerciseID
        self.title = title
        self.sets = sets
        self.tempo = tempo
        self.notes = notes
        self.substituteExerciseIDs = substituteExerciseIDs
    }

    /// Convenience: `count` identical working sets.
    public static func uniform(
        exerciseID: UUID,
        count: Int,
        target: RepTarget,
        rest: RestPrescription,
        tempo: Tempo? = nil,
        notes: String = ""
    ) -> PlannedExercise {
        PlannedExercise(
            exerciseID: exerciseID,
            sets: (0..<count).map { _ in PlannedSet(target: target, restAfter: rest) },
            tempo: tempo,
            notes: notes
        )
    }
}

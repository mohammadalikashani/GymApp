import Foundation
import SwiftData
import GymDomain
import GymCore

public enum RepositoryError: Error {
    case decoding(String)
}

/// Main-actor repository over the SwiftData store. Every write is saved immediately, so workout events
/// survive the app being killed right after a tap.
@MainActor
public final class GymRepository {
    public let container: ModelContainer
    public var context: ModelContext { container.mainContext }

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }()
    private let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    public init(container: ModelContainer) {
        self.container = container
        container.mainContext.autosaveEnabled = false
    }

    private func save() throws {
        if context.hasChanges { try context.save() }
    }

    private func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do { return try decoder.decode(type, from: data) }
        catch { throw RepositoryError.decoding("\(T.self): \(error)") }
    }

    // MARK: - Exercises

    public func exercises(includeArchived: Bool = false) throws -> [Exercise] {
        let records = try context.fetch(FetchDescriptor<ExerciseRecord>(predicate: #Predicate { $0.deletedAt == nil }))
        return try records
            .filter { includeArchived || $0.archivedAt == nil }
            .map { try decode(Exercise.self, $0.payload) }
    }

    public func exercise(id: UUID) throws -> Exercise? {
        try exerciseRecord(id).map { try decode(Exercise.self, $0.payload) }
    }

    public func exercisesByID() throws -> [UUID: Exercise] {
        Dictionary(try exercises(includeArchived: true).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    public func save(_ exercise: Exercise) throws {
        let r = try exerciseRecord(exercise.id) ?? { let n = ExerciseRecord(); n.id = exercise.id; context.insert(n); return n }()
        r.payload = try encoder.encode(exercise)
        r.searchKey = PersianText.searchKey(([exercise.name.en, exercise.name.fa] + exercise.aliases).joined(separator: " "))
        r.archivedAt = exercise.archivedAt
        r.updatedAt = .now
        try save()
    }

    /// Search by any name or alias in either language (normalised).
    public func searchExercises(_ query: String) throws -> [Exercise] {
        let key = PersianText.searchKey(query)
        guard !key.isEmpty else { return try exercises() }
        let records = try context.fetch(FetchDescriptor<ExerciseRecord>(predicate: #Predicate { $0.deletedAt == nil && $0.archivedAt == nil }))
        return try records.filter { $0.searchKey.contains(key) }.map { try decode(Exercise.self, $0.payload) }
    }

    private func exerciseRecord(_ id: UUID) throws -> ExerciseRecord? {
        var d = FetchDescriptor<ExerciseRecord>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    // MARK: - Media

    public func media(id: UUID) throws -> MediaAsset? {
        var d = FetchDescriptor<MediaRecord>(predicate: #Predicate { $0.id == id && $0.deletedAt == nil })
        d.fetchLimit = 1
        return try context.fetch(d).first.map { try decode(MediaAsset.self, $0.payload) }
    }

    public func allMedia() throws -> [MediaAsset] {
        try context.fetch(FetchDescriptor<MediaRecord>(predicate: #Predicate { $0.deletedAt == nil }))
            .map { try decode(MediaAsset.self, $0.payload) }
    }

    public func save(_ media: MediaAsset) throws {
        let id = media.id
        var d = FetchDescriptor<MediaRecord>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        let r = try context.fetch(d).first ?? { let n = MediaRecord(); n.id = id; context.insert(n); return n }()
        r.payload = try encoder.encode(media)
        r.deletedAt = nil
        r.updatedAt = .now
        try save()
    }

    public func deleteMedia(id: UUID) throws {
        var d = FetchDescriptor<MediaRecord>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        if let r = try context.fetch(d).first { r.deletedAt = .now; r.updatedAt = .now }
        try save()
    }

    // MARK: - Plans

    public func plans(includeArchived: Bool = true) throws -> [WorkoutPlan] {
        let records = try context.fetch(FetchDescriptor<PlanRecord>(predicate: #Predicate { $0.deletedAt == nil },
                                                                    sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]))
        return try records.filter { includeArchived || $0.status != PlanStatus.archived.rawValue }
            .map { try decode(WorkoutPlan.self, $0.payload) }
    }

    public func plan(id: UUID) throws -> WorkoutPlan? {
        try planRecord(id).map { try decode(WorkoutPlan.self, $0.payload) }
    }

    public func activePlan() throws -> WorkoutPlan? {
        try plans().first { $0.status == .active }
    }

    public func save(_ plan: WorkoutPlan) throws {
        var plan = plan
        plan.updatedAt = .now
        let r = try planRecord(plan.id) ?? { let n = PlanRecord(); n.id = plan.id; context.insert(n); return n }()
        r.payload = try encoder.encode(plan)
        r.status = plan.status.rawValue
        r.title = plan.title
        r.updatedAt = plan.updatedAt
        try save()
    }

    /// Make one plan active; any other active plan is archived (history is kept).
    public func activate(planID: UUID) throws {
        for var p in try plans() {
            if p.id == planID { p.status = .active; try save(p) }
            else if p.status == .active { p.status = .archived; try save(p) }
        }
    }

    /// Plans with workout history can only be archived; deleting is refused.
    public func deletePlan(id: UUID) throws -> Bool {
        let hasHistory = try !context.fetch(FetchDescriptor<SessionRecord>(predicate: #Predicate { $0.planID == id && $0.deletedAt == nil })).isEmpty
        guard !hasHistory, let r = try planRecord(id) else { return false }
        r.deletedAt = .now
        try save()
        return true
    }

    private func planRecord(_ id: UUID) throws -> PlanRecord? {
        var d = FetchDescriptor<PlanRecord>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        return try context.fetch(d).first
    }

    // MARK: - Sessions & events

    public func save(_ session: WorkoutSession) throws {
        let id = session.id
        var d = FetchDescriptor<SessionRecord>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        let r = try context.fetch(d).first ?? { let n = SessionRecord(); n.id = id; context.insert(n); return n }()
        r.payload = try encoder.encode(session)
        r.planID = session.planID
        r.planDayID = session.planDayID
        r.startedAt = session.startedAt
        r.endedAt = session.endedAt
        r.status = session.status.rawValue
        r.updatedAt = .now
        try save()
    }

    public func session(id: UUID) throws -> WorkoutSession? {
        var d = FetchDescriptor<SessionRecord>(predicate: #Predicate { $0.id == id && $0.deletedAt == nil })
        d.fetchLimit = 1
        return try context.fetch(d).first.map { try decode(WorkoutSession.self, $0.payload) }
    }

    /// The unfinished workout to resume after a crash/reboot, if any (most recent first).
    public func unfinishedSession() throws -> WorkoutSession? {
        let active = SessionStatus.active.rawValue, paused = SessionStatus.paused.rawValue
        var d = FetchDescriptor<SessionRecord>(
            predicate: #Predicate { ($0.status == active || $0.status == paused) && $0.deletedAt == nil },
            sortBy: [SortDescriptor(\.startedAt, order: .reverse)])
        d.fetchLimit = 1
        return try context.fetch(d).first.map { try decode(WorkoutSession.self, $0.payload) }
    }

    /// Finished sessions, newest first, optionally within an interval.
    public func finishedSessions(in interval: DateInterval? = nil) throws -> [WorkoutSession] {
        let finished = SessionStatus.finished.rawValue
        let records: [SessionRecord]
        if let interval {
            let lo = interval.start, hi = interval.end
            records = try context.fetch(FetchDescriptor<SessionRecord>(
                predicate: #Predicate { $0.status == finished && $0.deletedAt == nil && $0.startedAt >= lo && $0.startedAt < hi },
                sortBy: [SortDescriptor(\.startedAt, order: .reverse)]))
        } else {
            records = try context.fetch(FetchDescriptor<SessionRecord>(
                predicate: #Predicate { $0.status == finished && $0.deletedAt == nil },
                sortBy: [SortDescriptor(\.startedAt, order: .reverse)]))
        }
        return try records.map { try decode(WorkoutSession.self, $0.payload) }
    }

    /// Appends events (idempotent by event id) and saves immediately.
    public func append(_ events: [SessionEvent]) throws {
        guard !events.isEmpty else { return }
        let sessionID = events[0].sessionID
        let existing = Set(try context.fetch(FetchDescriptor<EventRecord>(predicate: #Predicate { $0.sessionID == sessionID })).map(\.id))
        for e in events where !existing.contains(e.id) {
            let r = EventRecord()
            r.id = e.id
            r.sessionID = e.sessionID
            r.lamport = e.lamport
            r.wall = e.timestamp.wall
            r.payload = try encoder.encode(e)
            context.insert(r)
        }
        try save()
    }

    public func events(sessionID: UUID) throws -> [SessionEvent] {
        try context.fetch(FetchDescriptor<EventRecord>(predicate: #Predicate { $0.sessionID == sessionID }))
            .map { try decode(SessionEvent.self, $0.payload) }
            .sorted(by: SessionEvent.canonicalOrder)
    }

    /// Permanently removes a workout: its header, events and history rows. Plans and exercises are untouched.
    /// Afterwards it no longer affects history, "last time", records, suggestions or the day rotation.
    public func deleteSession(id: UUID) throws {
        for r in try context.fetch(FetchDescriptor<SessionRecord>(predicate: #Predicate { $0.id == id })) { context.delete(r) }
        for r in try context.fetch(FetchDescriptor<EventRecord>(predicate: #Predicate { $0.sessionID == id })) { context.delete(r) }
        for r in try context.fetch(FetchDescriptor<SetLogRecord>(predicate: #Predicate { $0.sessionID == id })) { context.delete(r) }
        try save()
    }

    /// Permanently removes every finished or abandoned workout (keeps an unfinished one so it can still be resumed).
    /// Returns the number of workouts deleted.
    @discardableResult
    public func deleteAllHistory() throws -> Int {
        let active = SessionStatus.active.rawValue, paused = SessionStatus.paused.rawValue
        let sessions = try context.fetch(FetchDescriptor<SessionRecord>(predicate: #Predicate { $0.status != active && $0.status != paused }))
        let ids = sessions.map(\.id)
        for id in ids { try deleteSession(id: id) }
        return ids.count
    }

    // MARK: - Set logs (history projection)

    /// Replaces the history rows of a session (used when a session finishes or is re-merged).
    public func replaceSetLogs(sessionID: UUID, with logs: [SetLog]) throws {
        for r in try context.fetch(FetchDescriptor<SetLogRecord>(predicate: #Predicate { $0.sessionID == sessionID })) {
            context.delete(r)
        }
        for log in logs {
            let r = SetLogRecord()
            r.id = log.id
            r.sessionID = log.sessionID
            r.exerciseID = log.exerciseID
            r.completedAt = log.completedAt
            r.status = log.status.rawValue
            r.weightKg = log.result.weightKg
            r.reps = log.result.reps
            r.payload = try encoder.encode(log)
            context.insert(r)
        }
        try save()
    }

    public func setLogs(exerciseID: UUID) throws -> [SetLog] {
        try context.fetch(FetchDescriptor<SetLogRecord>(predicate: #Predicate { $0.exerciseID == exerciseID },
                                                        sortBy: [SortDescriptor(\.completedAt)]))
            .map { try decode(SetLog.self, $0.payload) }
    }

    public func setLogs(sessionID: UUID) throws -> [SetLog] {
        try context.fetch(FetchDescriptor<SetLogRecord>(predicate: #Predicate { $0.sessionID == sessionID },
                                                        sortBy: [SortDescriptor(\.completedAt)]))
            .map { try decode(SetLog.self, $0.payload) }
    }

    public func allSetLogs() throws -> [SetLog] {
        try context.fetch(FetchDescriptor<SetLogRecord>(sortBy: [SortDescriptor(\.completedAt)]))
            .map { try decode(SetLog.self, $0.payload) }
    }

    // MARK: - Body weight

    public func bodyWeights() throws -> [BodyWeightEntry] {
        try context.fetch(FetchDescriptor<BodyWeightRecord>(predicate: #Predicate { $0.deletedAt == nil },
                                                            sortBy: [SortDescriptor(\.measuredAt, order: .reverse)]))
            .map { BodyWeightEntry(id: $0.id, measuredAt: $0.measuredAt, kilograms: $0.kilograms, note: $0.note) }
    }

    public func save(_ entry: BodyWeightEntry) throws {
        let id = entry.id
        var d = FetchDescriptor<BodyWeightRecord>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        let r = try context.fetch(d).first ?? { let n = BodyWeightRecord(); n.id = id; context.insert(n); return n }()
        r.measuredAt = entry.measuredAt
        r.kilograms = entry.kilograms
        r.note = entry.note
        r.updatedAt = .now
        try save()
    }

    public func deleteBodyWeight(id: UUID) throws {
        var d = FetchDescriptor<BodyWeightRecord>(predicate: #Predicate { $0.id == id })
        d.fetchLimit = 1
        if let r = try context.fetch(d).first { r.deletedAt = .now; r.updatedAt = .now }
        try save()
    }
}

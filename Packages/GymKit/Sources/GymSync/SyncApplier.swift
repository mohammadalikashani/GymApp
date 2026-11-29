import Foundation
import GymDomain
import GymCore
import GymPersistence

/// Applies data received from the other device to the local store. Idempotent: applying the same message
/// twice, or messages in any order, ends in the same state.
@MainActor
public enum SyncApplier {
    /// Watch side: replace plans/exercises/media with the phone's copy (the phone is the source of truth for plans).
    public static func apply(_ bundle: PlanSyncBundle, to repository: GymRepository) throws {
        for media in bundle.media { try repository.save(media) }
        for exercise in bundle.exercises { try repository.save(exercise) }
        let incoming = Set(bundle.plans.map(\.id))
        for plan in bundle.plans { try repository.save(plan) }
        // Plans removed on the phone disappear from the watch list (history keeps its own snapshots).
        for plan in try repository.plans() where !incoming.contains(plan.id) {
            var archived = plan
            archived.status = .archived
            try repository.save(archived)
        }
    }

    public struct SessionResult: Sendable, Equatable {
        public var sessionID: UUID
        public var newEvents: [SessionEvent]
        public var status: SessionStatus
    }

    /// Both sides: store the session header (if new) and any unseen events; when the workout is over,
    /// write its history rows. Returns what changed so a live screen can merge the new events.
    @discardableResult
    public static func apply(_ batch: SessionSyncBatch, to repository: GymRepository) throws -> SessionResult {
        let id = batch.session.id
        let known = Set(try repository.events(sessionID: id).map(\.id))
        let fresh = batch.events.filter { $0.sessionID == id && !known.contains($0.id) }

        var session = try repository.session(id: id) ?? batch.session
        try repository.append(fresh)
        let events = try repository.events(sessionID: id)
        let state = SessionState(day: session.daySnapshot, events: events)

        session.status = state.status
        if let end = state.end, state.status == .finished || state.status == .abandoned {
            session.endedAt = end.wall
        }
        try repository.save(session)
        if state.status == .finished {
            try repository.replaceSetLogs(sessionID: id, with: state.setLogs(sessionID: id))
        }
        return SessionResult(sessionID: id, newEvents: fresh, status: state.status)
    }
}

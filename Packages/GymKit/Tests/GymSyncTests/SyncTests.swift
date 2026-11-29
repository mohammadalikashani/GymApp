import Foundation
import Testing
import GymDomain
import GymCore
import GymPersistence
@testable import GymSync

@MainActor
@Suite("Phone ⇄ Watch sync")
struct SyncTests {
    let exID: UUID
    let day: PlanDay

    init() {
        let id = UUID()
        exID = id
        day = PlanDay(name: "Day 1", blocks: [.single(.uniform(exerciseID: id, count: 3, target: .range(12, 15), rest: .seconds(45)))])
    }

    func store() throws -> GymRepository { GymRepository(container: try GymStoreFactory.makeContainer(inMemory: true)) }

    @Test func envelopeRoundTrip() throws {
        let session = WorkoutSession(planID: nil, planDayID: nil, planTitle: "P", daySnapshot: day, startedAt: Date(timeIntervalSince1970: 1_800_000_000), originDevice: .watch)
        var e = WorkoutEngine(sessionID: session.id, deviceID: "watch", day: day, clock: ManualClock())
        e.start(); e.completeSet(SetResult(reps: 12, weightKg: 12.5))
        let env = SyncEnvelope(.session(SessionSyncBatch(session: session, events: e.events)))
        let back = try SyncEnvelope.decode(env.encoded())
        guard case .session(let batch) = back.payload else { Issue.record("wrong payload"); return }
        #expect(batch.events == e.events)
        #expect(batch.session == session)
    }

    @Test func bundleReplacesPlansOnWatch() throws {
        let watch = try store()
        let ex = Exercise(id: exID, name: .init(en: "Fly", fa: "فلای"))
        var plan = WorkoutPlan(title: "A", status: .active, days: [day])
        let bundle = PlanSyncBundle(plans: [plan], exercises: [ex], media: [], preferences: .init(), language: .persian, saveWorkoutsToHealth: true)
        try SyncApplier.apply(bundle, to: watch)
        try SyncApplier.apply(bundle, to: watch)                // idempotent
        #expect(try watch.plans().count == 1)
        #expect(try watch.exercise(id: exID)?.name.fa == "فلای")

        plan.title = "A (edited)"
        let newPlan = WorkoutPlan(title: "B", status: .active, days: [day])
        try SyncApplier.apply(PlanSyncBundle(plans: [newPlan], exercises: [ex], media: [], preferences: .init(),
                                             language: .persian, saveWorkoutsToHealth: true), to: watch)
        #expect(try watch.activePlan()?.id == newPlan.id)
        #expect(try watch.plan(id: plan.id)?.status == .archived)
    }

    @Test func fingerprintIgnoresTimestampsButSeesContent() {
        let plan = WorkoutPlan(title: "A", status: .active, days: [day])
        var b1 = PlanSyncBundle(plans: [plan], exercises: [], media: [], preferences: .init(), language: .english, saveWorkoutsToHealth: true)
        var b2 = b1
        b2.plans[0].updatedAt = .now.addingTimeInterval(500)
        #expect(b1.fingerprint == b2.fingerprint)
        b1.plans[0].title = "B"
        #expect(b1.fingerprint != b2.fingerprint)
    }

    /// The full offline scenario: watch runs a workout disconnected, then everything arrives on the phone
    /// late, duplicated and out of order. The phone ends with exactly the watch's history.
    @Test func watchWorkoutReachesPhoneInAnyOrder() throws {
        let phone = try store(), watch = try store()
        let clock = ManualClock()
        let session = WorkoutSession(planID: UUID(), planDayID: day.id, planTitle: "P", daySnapshot: day,
                                     startedAt: clock.now().wall, originDevice: .watch)
        try watch.save(session)
        var engine = WorkoutEngine(sessionID: session.id, deviceID: "watch", day: day, clock: clock)
        var batches: [SessionSyncBatch] = []
        func record(_ events: [SessionEvent]) throws {
            try watch.append(events)
            batches.append(SessionSyncBatch(session: session, events: events))
        }
        try record(engine.start())
        for w in [12.0, 12.0, 14.0] { clock.advance(90); try record(engine.completeSet(SetResult(reps: 12, weightKg: w))) }
        clock.advance(30)
        try record(engine.finish())

        // Delivery: reversed, with duplicates.
        for batch in (batches + batches.prefix(2)).reversed() { try SyncApplier.apply(batch, to: phone) }

        let onPhone = try #require(try phone.session(id: session.id))
        #expect(onPhone.status == .finished)
        #expect(onPhone.endedAt != nil)
        #expect(try phone.events(sessionID: session.id).count == engine.events.count)
        let logs = try phone.setLogs(sessionID: session.id)
        #expect(logs.map(\.result.weightKg) == [12, 12, 14], "\(logs.map { ($0.setIndex, $0.result.weightKg as Any, $0.completedAt.timeIntervalSince1970) })")
        #expect(try phone.finishedSessions().map(\.id) == [session.id])
    }

    @Test func liveMirroringReportsOnlyNewEvents() throws {
        let phone = try store()
        let clock = ManualClock()
        let session = WorkoutSession(planID: nil, planDayID: nil, planTitle: "P", daySnapshot: day, startedAt: clock.now().wall, originDevice: .phone)
        var engine = WorkoutEngine(sessionID: session.id, deviceID: "watch", day: day, clock: clock)
        let first = engine.start() + engine.completeSet(SetResult(reps: 12))
        let r1 = try SyncApplier.apply(SessionSyncBatch(session: session, events: first), to: phone)
        #expect(r1.newEvents.count == first.count)
        #expect(r1.status == .active)
        let r2 = try SyncApplier.apply(SessionSyncBatch(session: session, events: first), to: phone)
        #expect(r2.newEvents.isEmpty)
        #expect(try phone.unfinishedSession()?.id == session.id)   // phone can pick up a watch-started workout
    }
}

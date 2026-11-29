import Foundation
import Testing
@testable import GymDomain

@Suite("Domain values")
struct DomainTests {
    @Test func tempoParsing() {
        #expect(Tempo("1-0-2") == Tempo(eccentric: 1, pause: 0, concentric: 2))
        #expect(Tempo("3 – 1 – 1")?.description == "3-1-1")
        #expect(Tempo("1-0") == nil)
        #expect(Tempo("a-b-c") == nil)
    }

    @Test func repTargetBounds() {
        #expect(RepTarget.range(12, 15).minimumReps == 12)
        #expect(RepTarget.range(12, 15).maximumReps == 15)
        #expect(RepTarget.exact(8).maximumReps == 8)
        #expect(RepTarget.unspecified.minimumReps == nil)
        #expect(RepTarget.failure(hint: nil).maximumReps == nil)
        #expect(RepTarget.duration(.init(seconds: 30)).isTimeBased)
    }

    @Test func restPolicy() {
        let r = DurationRange(minSeconds: 45, maxSeconds: 60)
        #expect(RestRangePolicy.maximum.seconds(for: r) == 60)
        #expect(RestRangePolicy.minimum.seconds(for: r) == 45)
    }

    @Test func localizedTextFallsBack() {
        let t = LocalizedText(en: "", fa: "پلانک")
        #expect(t.resolved(.english) == "پلانک")
        #expect(LocalizedText(en: "Plank", fa: "پلانک").resolved(.persian) == "پلانک")
    }

    @Test func planAndEventsRoundTripThroughJSON() throws {
        let ex = UUID()
        let day = PlanDay(name: "روز ۱", blocks: [
            PlanBlock(kind: .activity, activity: Activity(title: .init(en: "Elliptical", fa: "الپتیکال"), duration: .init(seconds: 600), restAfter: .seconds(120))),
            .single(PlannedExercise(exerciseID: ex, sets: [
                PlannedSet(kind: .warmup, target: .exact(15), restAfter: .none),
                PlannedSet(target: .range(12, 15), restAfter: .range(.init(minSeconds: 45, maxSeconds: 60))),
                PlannedSet(target: .failure(hint: .init(minSeconds: 30, maxSeconds: 40)), restAfter: .unspecified),
                PlannedSet(target: .unspecified),
            ], tempo: Tempo("1-0-2"))),
        ])
        let plan = WorkoutPlan(title: "Plan", status: .active, days: [day])
        let data = try JSONEncoder().encode(plan)
        #expect(try JSONDecoder().decode(WorkoutPlan.self, from: data) == plan)

        let event = SessionEvent(sessionID: UUID(), deviceID: "watch", lamport: 3,
                                 timestamp: EventTimestamp(wall: Date(timeIntervalSince1970: 1_800_000_000), bootID: "b", uptime: 12.5),
                                 kind: .setLogged(SetRef(plannedExerciseID: ex, setIndex: 1), SetResult(reps: 12, weightKg: 12.5)))
        #expect(try JSONDecoder().decode(SessionEvent.self, from: JSONEncoder().encode(event)) == event)
    }

    @Test func timestampUsesMonotonicWithinBootAndWallAcrossReboot() {
        let a = EventTimestamp(wall: Date(timeIntervalSince1970: 0), bootID: "b1", uptime: 100)
        let sameBootClockChanged = EventTimestamp(wall: Date(timeIntervalSince1970: 9999), bootID: "b1", uptime: 160)
        #expect(a.seconds(to: sameBootClockChanged) == 60)
        let afterReboot = EventTimestamp(wall: Date(timeIntervalSince1970: 90), bootID: "b2", uptime: 3)
        #expect(a.seconds(to: afterReboot) == 90)
    }
}

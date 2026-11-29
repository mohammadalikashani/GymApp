import Foundation
import Testing
import GymDomain
import GymCore
@testable import GymPersistence

@MainActor
@Suite("Repository")
struct RepositoryTests {
    let repo: GymRepository

    init() throws {
        repo = GymRepository(container: try GymStoreFactory.makeContainer(inMemory: true))
    }

    func samplePlan(exerciseID: UUID) -> WorkoutPlan {
        WorkoutPlan(title: "Plan A", status: .active, days: [
            PlanDay(name: "Day 1", blocks: [.single(.uniform(exerciseID: exerciseID, count: 3, target: .range(12, 15), rest: .seconds(45)))]),
        ])
    }

    @Test func exerciseRoundTripAndBilingualSearch() throws {
        let ex = Exercise(name: .init(en: "Machine Chest Press", fa: "پرس سینه دستگاه"), aliases: ["chest press"], equipment: [.machine])
        try repo.save(ex)
        #expect(try repo.exercise(id: ex.id) == ex)
        #expect(try repo.searchExercises("پرس سينه").map(\.id) == [ex.id])   // Arabic yeh still matches
        #expect(try repo.searchExercises("CHEST").map(\.id) == [ex.id])
        #expect(try repo.searchExercises("squat").isEmpty)
        var archived = ex
        archived.archivedAt = .now
        try repo.save(archived)
        #expect(try repo.exercises().isEmpty)
        #expect(try repo.exercises(includeArchived: true).count == 1)
    }

    @Test func activatingAPlanArchivesThePreviousOne() throws {
        let a = samplePlan(exerciseID: UUID())
        var b = samplePlan(exerciseID: UUID()); b.status = .draft; b.title = "Plan B"
        try repo.save(a); try repo.save(b)
        try repo.activate(planID: b.id)
        #expect(try repo.activePlan()?.id == b.id)
        #expect(try repo.plan(id: a.id)?.status == .archived)
    }

    @Test func planWithHistoryCannotBeDeleted() throws {
        let plan = samplePlan(exerciseID: UUID())
        try repo.save(plan)
        try repo.save(WorkoutSession(planID: plan.id, planDayID: plan.days[0].id, planTitle: plan.title,
                                     daySnapshot: plan.days[0], startedAt: .now, originDevice: .phone))
        #expect(try repo.deletePlan(id: plan.id) == false)
        let fresh = samplePlan(exerciseID: UUID())
        try repo.save(fresh)
        #expect(try repo.deletePlan(id: fresh.id) == true)
        #expect(try repo.plan(id: fresh.id) != nil)        // soft-deleted record still decodable by id…
        #expect(try repo.plans().contains { $0.id == fresh.id } == false)   // …but hidden from lists
    }

    @Test func workoutSurvivesRestartAndKeepsSnapshot() throws {
        let exID = UUID()
        var plan = samplePlan(exerciseID: exID)
        try repo.save(plan)
        let clock = ManualClock()
        let session = WorkoutSession(planID: plan.id, planDayID: plan.days[0].id, planTitle: plan.title,
                                     daySnapshot: plan.days[0], startedAt: clock.now().wall, originDevice: .phone)
        try repo.save(session)
        var engine = WorkoutEngine(sessionID: session.id, deviceID: "phone", day: session.daySnapshot, clock: clock)
        try repo.append(engine.start())
        clock.advance(30)
        try repo.append(engine.completeSet(SetResult(reps: 12, weightKg: 12)))
        try repo.append(engine.events)   // re-appending is idempotent

        // Trainer plan edited afterwards: the running session keeps its snapshot.
        plan.days[0].blocks[0].exercises[0].sets.removeLast()
        try repo.save(plan)

        // "App restart": new repository over the same container.
        let reopened = GymRepository(container: repo.container)
        let resumed = try #require(try reopened.unfinishedSession())
        #expect(resumed.id == session.id)
        #expect(resumed.daySnapshot.blocks[0].exercises[0].sets.count == 3)
        let events = try reopened.events(sessionID: session.id)
        #expect(events.count == 3)
        clock.advance(10)
        let restored = WorkoutEngine(sessionID: session.id, deviceID: "phone", day: resumed.daySnapshot, events: events, clock: clock)
        #expect(restored.state.currentRest(now: clock.now())?.remainingSeconds == 35)
        #expect(restored.state.currentStep?.ref.setIndex == 1)
    }

    @Test func finishingWritesHistoryAndLastTwoPerformances() throws {
        let exID = UUID()
        let plan = samplePlan(exerciseID: exID)
        let clock = ManualClock()
        for (day, weight) in [(0.0, 10.0), (2.0, 12.0), (4.0, 14.0)] {
            clock.advance(day * 86_400)
            var s = WorkoutSession(planID: plan.id, planDayID: plan.days[0].id, planTitle: plan.title,
                                   daySnapshot: plan.days[0], startedAt: clock.now().wall, originDevice: .phone)
            var e = WorkoutEngine(sessionID: s.id, deviceID: "phone", day: s.daySnapshot, clock: clock)
            e.start()
            for _ in 0..<3 { clock.advance(60); e.completeSet(SetResult(reps: 12, weightKg: weight)) }
            e.finish()
            s.status = .finished; s.endedAt = clock.now().wall
            try repo.save(s)
            try repo.append(e.events)
            try repo.replaceSetLogs(sessionID: s.id, with: e.state.setLogs(sessionID: s.id))
        }
        #expect(try repo.unfinishedSession() == nil)
        #expect(try repo.finishedSessions().count == 3)
        let recent = PerformanceHistory.recent(try repo.setLogs(exerciseID: exID), exerciseID: exID)
        #expect(recent.map { $0.sets.first?.result.weightKg } == [14, 12])
        #expect(recent[0].sets.count == 3)
    }

    @Test func deletingAWorkoutRemovesItFromHistoryAndPerformance() throws {
        let exID = UUID()
        let plan = samplePlan(exerciseID: exID)
        let clock = ManualClock()
        var ids: [UUID] = []
        for weight in [10.0, 12.0] {
            clock.advance(86_400)
            var s = WorkoutSession(planID: plan.id, planDayID: plan.days[0].id, planTitle: plan.title,
                                   daySnapshot: plan.days[0], startedAt: clock.now().wall, originDevice: .phone)
            var e = WorkoutEngine(sessionID: s.id, deviceID: "phone", day: s.daySnapshot, clock: clock)
            e.start(); e.completeSet(SetResult(reps: 12, weightKg: weight)); e.finish()
            s.status = .finished; s.endedAt = clock.now().wall
            try repo.save(s); try repo.append(e.events)
            try repo.replaceSetLogs(sessionID: s.id, with: e.state.setLogs(sessionID: s.id))
            ids.append(s.id)
        }
        try repo.deleteSession(id: ids[1])
        #expect(try repo.finishedSessions().map(\.id) == [ids[0]])
        #expect(try repo.events(sessionID: ids[1]).isEmpty)
        let recent = PerformanceHistory.recent(try repo.setLogs(exerciseID: exID), exerciseID: exID)
        #expect(recent.map(\.sessionID) == [ids[0]])

        // Delete all keeps an unfinished workout.
        let open = WorkoutSession(planID: plan.id, planDayID: plan.days[0].id, planTitle: plan.title,
                                  daySnapshot: plan.days[0], startedAt: clock.now().wall, originDevice: .phone)
        try repo.save(open)
        #expect(try repo.deleteAllHistory() == 1)
        #expect(try repo.finishedSessions().isEmpty)
        #expect(try repo.allSetLogs().isEmpty)
        #expect(try repo.unfinishedSession()?.id == open.id)
        #expect(try repo.deletePlan(id: plan.id) == false)   // the open workout still references the plan
    }

    @Test func bodyWeightCRUD() throws {
        let e = BodyWeightEntry(measuredAt: .now, kilograms: 82.4, note: "morning")
        try repo.save(e)
        var edited = e; edited.kilograms = 82.1
        try repo.save(edited)
        #expect(try repo.bodyWeights().map(\.kilograms) == [82.1])
        try repo.deleteBodyWeight(id: e.id)
        #expect(try repo.bodyWeights().isEmpty)
    }
}

@MainActor
@Suite("Seed library & offline readiness")
struct SeedTests {
    static let seedDir: URL = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Apps/iOS/Resources/SeedLibrary")

    @Test func seedImportsOnceAndIsReadyOffline() throws {
        let repo = GymRepository(container: try GymStoreFactory.makeContainer(inMemory: true))
        let seed = try SeedLibrary(libraryJSON: Data(contentsOf: Self.seedDir.appendingPathComponent("library.json")))
        #expect(try repo.importSeed(seed) == seed.count)
        #expect(try repo.importSeed(seed) == 0)   // idempotent
        let all = try repo.exercises()
        #expect(all.count == seed.count)
        #expect(all.allSatisfy { !$0.name.en.isEmpty && !$0.name.fa.isEmpty })

        // Search by the Persian name as written in the trainer PDF.
        #expect(try repo.searchExercises("H دستگاه دستگیره افقی").first?.name.en == "Hammer Strength Row (Horizontal Grip)")
        #expect(try repo.searchExercises("جلوران دستگاه").first?.name.en == "Leg Extension")

        let locator = MediaLocator(bundledDirectory: Self.seedDir, importedDirectory: FileManager.default.temporaryDirectory)
        let plan = WorkoutPlan(title: "All", days: [PlanDay(name: "All", blocks: all.map {
            .single(.uniform(exerciseID: $0.id, count: 1, target: .exact(10), rest: .none))
        })])
        let readiness = try OfflineReadiness.check(plan: plan, repository: repo, locator: locator)
        #expect(readiness.isReady)
        #expect(readiness.noMedia.count == 1)   // Bird Dog has no public-domain demo
        #expect(readiness.exercisesWithMedia == seed.count - 1)
        for asset in try repo.allMedia() {
            #expect(locator.urls(for: asset).allSatisfy { $0.isFileURL })
        }
    }

    @Test func seedFillsMissingTextButKeepsUserEdits() throws {
        let repo = GymRepository(container: try GymStoreFactory.makeContainer(inMemory: true))
        let seed = try SeedLibrary(libraryJSON: Data(contentsOf: Self.seedDir.appendingPathComponent("library.json")))
        try repo.importSeed(seed)
        let all = try repo.exercises()
        #expect(all.allSatisfy { !$0.instructions.fa.isEmpty && !$0.commonMistakes.fa.isEmpty && !$0.commonMistakes.en.isEmpty })

        // Simulate an older install: Persian text missing, and a user edit on another field.
        var plank = try #require(all.first { $0.name.en == "Plank" })
        plank.instructions.fa = ""
        plank.commonMistakes.en = "my own note"
        try repo.save(plank)
        try repo.importSeed(seed)
        let updated = try #require(try repo.exercise(id: plank.id))
        #expect(!updated.instructions.fa.isEmpty)           // filled
        #expect(updated.commonMistakes.en == "my own note") // untouched
        #expect(updated.isTimed)                            // plank is a timed exercise
        #expect(try repo.exercises().filter(\.isTimed).count == 4)
    }

    @Test func missingFileIsDetected() throws {
        let repo = GymRepository(container: try GymStoreFactory.makeContainer(inMemory: true))
        let media = MediaAsset(kind: .video, fileNames: ["does-not-exist.mp4"], sha256: "x", byteSize: 1, source: .imported)
        try repo.save(media)
        let ex = Exercise(name: .init(en: "X"), mediaIDs: [media.id])
        try repo.save(ex)
        let plan = WorkoutPlan(title: "P", days: [PlanDay(name: "D", blocks: [.single(.uniform(exerciseID: ex.id, count: 1, target: .exact(5), rest: .none))])])
        let locator = MediaLocator(bundledDirectory: nil, importedDirectory: FileManager.default.temporaryDirectory)
        let r = try OfflineReadiness.check(plan: plan, repository: repo, locator: locator)
        #expect(!r.isReady)
        #expect(r.missingMedia == [ex.id])
    }
}

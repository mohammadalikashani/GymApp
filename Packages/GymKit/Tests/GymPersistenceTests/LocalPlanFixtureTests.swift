import Foundation
import Testing
import GymDomain
import GymCore
@testable import GymPersistence

/// Validates the private, hand-transcribed trainer plan in `local/plan.json` (git-ignored).
/// Skipped automatically when the file is absent (e.g. on CI or a fresh clone).
@MainActor
@Suite("Local trainer plan fixture")
struct LocalPlanFixtureTests {
    nonisolated static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    nonisolated static let planURL = root.appendingPathComponent("local/plan.json")
    nonisolated static var available: Bool { FileManager.default.fileExists(atPath: planURL.path) }

    struct Bundle: Decodable { var plan: WorkoutPlan }

    @Test(.enabled(if: LocalPlanFixtureTests.available))
    func decodesAndReferencesOnlySeedExercises() throws {
        let plan = try JSONDecoder().decode(Bundle.self, from: Data(contentsOf: Self.planURL)).plan
        #expect(plan.days.count == 5)

        let repo = GymRepository(container: try GymStoreFactory.makeContainer(inMemory: true))
        try repo.importSeed(SeedLibrary(libraryJSON: Data(contentsOf: SeedTests.seedDir.appendingPathComponent("library.json"))))
        let known = try repo.exercisesByID()
        let referenced = plan.days.flatMap { $0.blocks.flatMap { b in b.exercises.map(\.exerciseID) + [b.activity?.linkedExerciseID].compactMap { $0 } } }
        #expect(referenced.allSatisfy { known[$0] != nil })

        // Every day can be run end to end by the engine.
        for day in plan.days {
            let clock = ManualClock()
            var engine = WorkoutEngine(sessionID: UUID(), deviceID: "test", day: day, clock: clock)
            engine.start()
            var guardCount = 0
            while engine.state.currentStep != nil, guardCount < 500 {
                engine.completeSet(SetResult(reps: 10, weightKg: 10))
                clock.advance(120)
                guardCount += 1
            }
            engine.finish()
            #expect(engine.state.progress.setsCompleted == engine.state.sequence.setSteps.count)
        }
    }
}

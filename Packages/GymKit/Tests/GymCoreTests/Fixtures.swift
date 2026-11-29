import Foundation
import GymDomain
@testable import GymCore

/// A small day modelled on the real plan's shapes: warm-up activity, single exercises with rest ranges,
/// a per-set pyramid, and a superset.
enum Fixtures {
    static let flyID = UUID(uuidString: "00000000-0000-0000-0000-00000000F001")!
    static let pressID = UUID(uuidString: "00000000-0000-0000-0000-00000000F002")!
    static let plankID = UUID(uuidString: "00000000-0000-0000-0000-00000000F003")!
    static let birdDogID = UUID(uuidString: "00000000-0000-0000-0000-00000000F004")!

    static let fly = PlannedExercise.uniform(exerciseID: flyID, count: 3, target: .range(12, 15),
                                             rest: .seconds(45), tempo: Tempo("1-0-2"))
    static let press = PlannedExercise(exerciseID: pressID, sets: [
        PlannedSet(target: .exact(8), restAfter: .range(.init(minSeconds: 45, maxSeconds: 60))),
        PlannedSet(target: .exact(12), restAfter: .range(.init(minSeconds: 45, maxSeconds: 60))),
        PlannedSet(target: .exact(15), restAfter: .range(.init(minSeconds: 45, maxSeconds: 60))),
    ])
    static let plank = PlannedExercise.uniform(exerciseID: plankID, count: 3,
                                               target: .failure(hint: .init(minSeconds: 30, maxSeconds: 40)), rest: .none)
    static let birdDog = PlannedExercise.uniform(exerciseID: birdDogID, count: 3,
                                                 target: .duration(.init(seconds: 30)), rest: .seconds(30))

    static let coolDownID = UUID(uuidString: "00000000-0000-0000-0000-00000000C001")!
    static let day = PlanDay(name: "Day 1", blocks: [
        .single(fly),
        .single(press),
        PlanBlock(kind: .superset, exercises: [plank, birdDog]),
        PlanBlock(id: coolDownID, kind: .activity, activity: Activity(title: .init(en: "Bike", fa: "دوچرخه"),
                                                                      duration: .init(seconds: 600))),
    ])

    static let warmUpID = UUID(uuidString: "00000000-0000-0000-0000-00000000A001")!
    /// Warm-up (10 min, 120 s rest after) then one exercise.
    static let warmUpDay = PlanDay(name: "Legs", blocks: [
        PlanBlock(id: warmUpID, kind: .activity, activity: Activity(title: .init(en: "Elliptical", fa: "الپتیکال"),
                                                                    duration: .init(seconds: 600), restAfter: .seconds(120))),
        .single(fly),
    ])

    static func engine(clock: ManualClock = ManualClock(), device: String = "phone",
                       sessionID: UUID = UUID(uuidString: "00000000-0000-0000-0000-0000000005E5")!,
                       prefs: WorkoutPreferences = .init()) -> WorkoutEngine {
        WorkoutEngine(sessionID: sessionID, deviceID: device, day: day, preferences: prefs, clock: clock)
    }
}

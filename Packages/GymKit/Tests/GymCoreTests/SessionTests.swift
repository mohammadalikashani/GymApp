import Foundation
import Testing
import GymDomain
@testable import GymCore

@Suite("Workout sequence")
struct SequenceTests {
    @Test func singlesThenSupersetRoundRobin() {
        let seq = WorkoutSequence(day: Fixtures.day)
        let order = seq.steps.map { ($0.exerciseID, $0.ref.setIndex) }
        #expect(seq.steps.count == 13)
        #expect(seq.setSteps.count == 12)
        #expect(order.prefix(3).allSatisfy { $0.0 == Fixtures.flyID })
        #expect(seq.steps.last?.isActivity == true)
        // Superset alternates plank / bird-dog
        let tail = order.dropLast().suffix(6).map(\.0)
        #expect(tail == [Fixtures.plankID, Fixtures.birdDogID, Fixtures.plankID, Fixtures.birdDogID, Fixtures.plankID, Fixtures.birdDogID])
    }

    @Test func restPolicyAndSupersetTransition() {
        let seq = WorkoutSequence(day: Fixtures.day)
        let pressSet = SetRef(plannedExerciseID: Fixtures.press.id, setIndex: 0)
        #expect(seq.restSeconds(after: pressSet, policy: .maximum) == 60)
        #expect(seq.restSeconds(after: pressSet, policy: .minimum) == 45)
        #expect(seq.restSeconds(after: pressSet, policy: .midpoint) == 52)
        // No rest between plank and bird-dog; bird-dog's rest ends the round.
        #expect(seq.restSeconds(after: SetRef(plannedExerciseID: Fixtures.plank.id, setIndex: 0), policy: .maximum) == 0)
        #expect(seq.restSeconds(after: SetRef(plannedExerciseID: Fixtures.birdDog.id, setIndex: 0), policy: .maximum) == 30)
    }

    @Test func unspecifiedRestIsNilNotGuessed() {
        var day = Fixtures.day
        day.blocks[0].exercises[0].sets[0].restAfter = .unspecified
        let seq = WorkoutSequence(day: day)
        #expect(seq.restSeconds(after: SetRef(plannedExerciseID: Fixtures.fly.id, setIndex: 0), policy: .maximum) == nil)
    }
}

@Suite("Session flow")
struct SessionFlowTests {
    @Test func completeSetAdvancesAndAutoStartsRest() {
        let clock = ManualClock()
        var e = Fixtures.engine(clock: clock)
        e.start()
        #expect(e.state.currentStep?.ref == SetRef(plannedExerciseID: Fixtures.fly.id, setIndex: 0))
        clock.advance(40)
        e.completeSet(SetResult(reps: 12, weightKg: 12))
        #expect(e.state.currentStep?.ref.setIndex == 1)
        let rest = e.state.currentRest(now: e.now)
        #expect(rest?.totalSeconds == 45)
        #expect(rest?.remainingSeconds == 45)
        #expect(rest?.endsAt == clock.now().wall.addingTimeInterval(45))
    }

    @Test func autoRestCanBeDisabled() {
        var e = Fixtures.engine(prefs: .init(autoStartRest: false))
        e.start()
        e.completeSet(SetResult(reps: 12))
        #expect(e.state.currentRest(now: e.now) == nil)
    }

    @Test func fallbackRestWhenPlanIsSilent() {
        var e = Fixtures.engine(prefs: .init(fallbackRestSeconds: 75))
        var day = e.day
        day.blocks[0].exercises[0].sets[0].restAfter = .unspecified
        e = WorkoutEngine(sessionID: e.sessionID, deviceID: "phone", day: day, preferences: .init(fallbackRestSeconds: 75), clock: ManualClock())
        e.start()
        e.completeSet(SetResult(reps: 12))
        #expect(e.state.currentRest(now: e.now)?.totalSeconds == 75)
    }

    @Test func extendSkipAndExpiry() {
        let clock = ManualClock()
        var e = Fixtures.engine(clock: clock)
        e.start()
        e.completeSet(SetResult(reps: 12))           // rest 45
        clock.advance(10)
        e.extendRest(by: 15)
        e.extendRest(by: 30)                          // 90 total, 10 used
        #expect(e.state.currentRest(now: e.now)?.remainingSeconds == 80)
        clock.advance(80)
        #expect(e.state.currentRest(now: e.now) == nil) // expired exactly
        #expect(e.state.restSeconds(now: e.now) == 90)
        clock.advance(20)                              // standing around after timer: not counted as rest
        #expect(e.state.restSeconds(now: e.now) == 90)

        e.completeSet(SetResult(reps: 12))           // rest 45 again
        clock.advance(5)
        e.skipRest()
        #expect(e.state.currentRest(now: e.now) == nil)
        #expect(e.state.restSeconds(now: e.now) == 95)
    }

    @Test func extendAfterExpiryStartsFreshShortRest() {
        let clock = ManualClock()
        var e = Fixtures.engine(clock: clock)
        e.start()
        e.completeSet(SetResult(reps: 12))
        clock.advance(100)
        e.extendRest(by: 30)
        #expect(e.state.currentRest(now: e.now)?.remainingSeconds == 30)
    }

    @Test func pauseFreezesTotalsAndRestCountdown() {
        let clock = ManualClock()
        var e = Fixtures.engine(clock: clock)
        e.start()
        clock.advance(60)
        e.completeSet(SetResult(reps: 12))           // rest 45 starts at t=60
        clock.advance(15)
        e.pause()
        clock.advance(300)
        let r = e.state.currentRest(now: e.now)
        #expect(r?.remainingSeconds == 30)
        #expect(r?.isPaused == true)
        #expect(r?.endsAt == nil)
        #expect(e.state.totalSeconds(now: e.now) == 75)
        e.resume()
        clock.advance(10)
        #expect(e.state.currentRest(now: e.now)?.remainingSeconds == 20)
        #expect(e.state.totalSeconds(now: e.now) == 85)
        #expect(e.state.pausedSeconds(now: e.now) == 300)
        clock.advance(20)
        #expect(e.state.currentRest(now: e.now) == nil)
        #expect(e.state.restSeconds(now: e.now) == 45)
        #expect(e.state.workSeconds(now: e.now) == 60)
    }

    @Test func supersetFlowHasNoRestBetweenMembers() {
        let clock = ManualClock()
        var e = Fixtures.engine(clock: clock)
        e.start()
        e.skipExercise(Fixtures.fly.id)
        e.skipExercise(Fixtures.press.id)
        #expect(e.state.currentStep?.exerciseID == Fixtures.plankID)
        #expect(e.state.nextStep?.exerciseID == Fixtures.birdDogID)
        e.completeSet(SetResult(durationSeconds: 35))
        #expect(e.state.currentRest(now: e.now) == nil)
        #expect(e.state.currentStep?.exerciseID == Fixtures.birdDogID)
        e.completeSet(SetResult(durationSeconds: 30))
        #expect(e.state.currentRest(now: e.now)?.totalSeconds == 30)
        #expect(e.state.currentStep?.exerciseID == Fixtures.plankID)
        #expect(e.state.currentStep?.ref.setIndex == 1)
    }

    @Test func focusNavigatesAndPersists() {
        var e = Fixtures.engine()
        e.start()
        e.focus(Fixtures.press.id)
        #expect(e.state.currentStep?.exerciseID == Fixtures.pressID)
        #expect(e.state.nextStep?.exerciseID != Fixtures.pressID)
        // Rebuilt from events (recovery) → same focus.
        let rebuilt = SessionState(day: e.day, events: e.events)
        #expect(rebuilt.currentStep?.exerciseID == Fixtures.pressID)
    }

    @Test func progressCounts() {
        var e = Fixtures.engine()
        e.start()
        for _ in 0..<3 { e.completeSet(SetResult(reps: 12, weightKg: 12)) }
        e.skipExercise(Fixtures.press.id)
        let p = e.state.progress
        #expect(p.exercisesTotal == 4)
        #expect(p.exercisesCompleted == 1)
        #expect(p.exercisesSkipped == 1)
        #expect(p.exercisesRemaining == 2)
        #expect(p.setsCompleted == 3)
        #expect(p.setsSkipped == 3)
        #expect(p.setsTotal == 12)
        #expect(abs(p.fraction - 0.5) < 1e-9)
    }

    @Test func editAndClearSet() {
        var e = Fixtures.engine()
        e.start()
        let ref = SetRef(plannedExerciseID: Fixtures.fly.id, setIndex: 0)
        e.completeSet(SetResult(reps: 12, weightKg: 12))
        e.editSet(ref, result: SetResult(reps: 11, weightKg: 14))
        #expect(e.state.result(for: ref) == SetResult(reps: 11, weightKg: 14))
        e.clearSet(ref)
        #expect(e.state.result(for: ref) == nil)
        #expect(e.state.currentStep?.ref == ref)
    }

    @Test func noRestAfterTheVeryLastSet() {
        var e = Fixtures.engine()
        e.start()
        for id in [Fixtures.fly.id, Fixtures.press.id, Fixtures.plank.id, Fixtures.coolDownID] { e.skipExercise(id) }
        e.completeSet(SetResult(durationSeconds: 30))
        e.completeSet(SetResult(durationSeconds: 30))
        e.completeSet(SetResult(durationSeconds: 30))
        #expect(e.state.currentStep == nil)
        #expect(e.state.currentRest(now: e.now) == nil)
    }

    @Test func finishFreezesDurationsAndProducesHistory() {
        let clock = ManualClock()
        var e = Fixtures.engine(clock: clock)
        e.start()
        clock.advance(30)
        e.completeSet(SetResult(reps: 12, weightKg: 12))
        clock.advance(100)
        e.skipExercise(Fixtures.press.id)
        e.finish()
        clock.advance(1000)
        #expect(e.state.status == .finished)
        #expect(e.state.totalSeconds(now: e.now) == 130)
        #expect(e.state.restSeconds(now: e.now) == 45)
        #expect(e.completeSet(SetResult(reps: 1)).isEmpty)  // commands ignored after finish
        let logs = e.state.setLogs(sessionID: e.sessionID)
        #expect(logs.filter { $0.status == .completed }.count == 1)
        #expect(logs.filter { $0.status == .skipped }.count == 3)
        #expect(logs.first?.target == .range(12, 15))
    }
}

@Suite("Warm-up and cardio")
struct ActivityTests {
    func engine(_ clock: ManualClock) -> WorkoutEngine {
        WorkoutEngine(sessionID: UUID(), deviceID: "phone", day: Fixtures.warmUpDay, clock: clock)
    }

    @Test func warmUpIsTimedAndCountedSeparately() {
        let clock = ManualClock()
        var e = engine(clock)
        e.start()
        #expect(e.state.currentStep?.isActivity == true)
        #expect(e.state.runningActivity(now: e.now) == nil)        // not started yet
        clock.advance(20)                                          // walking to the elliptical
        e.startTimer()
        clock.advance(300)
        let running = e.state.runningActivity(now: e.now)
        #expect(running?.elapsedSeconds == 300)
        #expect(running?.remainingSeconds == 300)
        #expect(running?.targetReachedAt == clock.now().wall.addingTimeInterval(300))
        clock.advance(320)                                         // went a bit over 10 min
        e.completeTimer()
        let ref = SetRef(plannedExerciseID: Fixtures.warmUpID, setIndex: 0)
        #expect(e.state.result(for: ref)?.durationSeconds == 620)
        #expect(e.state.currentRest(now: e.now)?.totalSeconds == 120)   // trainer's rest after warm-up
        #expect(e.state.currentStep?.exerciseID == Fixtures.flyID)
        clock.advance(120)
        #expect(e.state.activitySeconds(now: e.now) == 620)
        #expect(e.state.restSeconds(now: e.now) == 120)
        #expect(e.state.totalSeconds(now: e.now) == 760)
        #expect(e.state.workSeconds(now: e.now) == 20)
    }

    @Test func activitiesAreNotCountedAsSets() {
        var e = engine(ManualClock())
        e.start()
        #expect(e.state.progress.setsTotal == 3)
        #expect(e.state.progress.exercisesTotal == 1)
        e.startTimer()
        e.completeTimer()
        #expect(e.state.progress.setsCompleted == 0)
    }

    @Test func pauseStopsWarmUpClock() {
        let clock = ManualClock()
        var e = engine(clock)
        e.start()
        e.startTimer()
        clock.advance(100)
        e.pause()
        clock.advance(500)
        #expect(e.state.runningActivity(now: e.now)?.elapsedSeconds == 100)
        #expect(e.state.runningActivity(now: e.now)?.targetReachedAt == nil)
        e.resume()
        clock.advance(50)
        #expect(e.state.runningActivity(now: e.now)?.elapsedSeconds == 150)
    }

    @Test func skippingWarmUpMovesOn() {
        var e = engine(ManualClock())
        e.start()
        e.skipExercise()
        #expect(e.state.currentStep?.exerciseID == Fixtures.flyID)
        #expect(e.state.activitySeconds(now: e.now) == 0)
    }

    @Test func warmUpSurvivesRestart() {
        let clock = ManualClock()
        var e = engine(clock)
        e.start()
        e.startTimer()
        clock.advance(200)
        let restored = WorkoutEngine(sessionID: e.sessionID, deviceID: "phone", day: e.day, events: e.events, clock: clock)
        #expect(restored.state.runningActivity(now: restored.now)?.elapsedSeconds == 200)
    }
}

@Suite("Timed sets (plank, bird-dog)")
struct TimedSetTests {
    @Test func plankTimerStopsEarlyAndCountsAsWork() {
        let clock = ManualClock()
        var e = Fixtures.engine(clock: clock)
        e.start()
        e.skipExercise(Fixtures.fly.id); e.skipExercise(Fixtures.press.id)
        #expect(e.state.currentStep?.exerciseID == Fixtures.plankID)
        clock.advance(10)
        e.startTimer()
        clock.advance(12)
        let running = e.state.runningActivity(now: e.now)
        #expect(running?.targetSeconds == 40)                    // "to failure (30–40 s)" counts down from 40
        #expect(running?.remainingSeconds == 28)
        clock.advance(13)
        e.completeTimer()                                        // done early at 25 s
        #expect(e.state.result(for: SetRef(plannedExerciseID: Fixtures.plank.id, setIndex: 0))?.durationSeconds == 25)
        #expect(e.state.currentStep?.exerciseID == Fixtures.birdDogID)   // superset partner, no rest in between
        #expect(e.state.currentRest(now: e.now) == nil)
        #expect(e.state.activitySeconds(now: e.now) == 0)       // holds are work, not warm-up
        #expect(e.state.workSeconds(now: e.now) == 35)
    }

    @Test func timerWithoutTargetCountsUp() {
        var day = Fixtures.day
        day.blocks[2].exercises[0].sets = day.blocks[2].exercises[0].sets.map { var s = $0; s.target = .failure(hint: nil); return s }
        let clock = ManualClock()
        var e = WorkoutEngine(sessionID: UUID(), deviceID: "p", day: day, clock: clock)
        e.start(); e.skipExercise(Fixtures.fly.id); e.skipExercise(Fixtures.press.id)
        e.startTimer()
        clock.advance(70)
        #expect(e.state.runningActivity(now: e.now)?.targetSeconds == nil)
        #expect(e.state.runningActivity(now: e.now)?.elapsedSeconds == 70)
        #expect(e.state.runningActivity(now: e.now)?.targetReachedAt == nil)
    }

    @Test func birdDogRestStartsAfterRound() {
        let clock = ManualClock()
        var e = Fixtures.engine(clock: clock)
        e.start(); e.skipExercise(Fixtures.fly.id); e.skipExercise(Fixtures.press.id)
        e.startTimer(); clock.advance(30); e.completeTimer()       // plank
        e.startTimer(); clock.advance(30); e.completeTimer()       // bird-dog ends the round
        #expect(e.state.currentRest(now: e.now)?.totalSeconds == 30)
    }
}

@Suite("Timer recovery")
struct RecoveryTests {
    @Test func appKilledMidRestRecoversFromEventsOnly() {
        let clock = ManualClock()
        var e = Fixtures.engine(clock: clock)
        e.start()
        clock.advance(20)
        e.completeSet(SetResult(reps: 12, weightKg: 12))   // rest 45
        let persisted = e.events
        clock.advance(25)                                   // app is dead for 25 s
        let restored = WorkoutEngine(sessionID: e.sessionID, deviceID: "phone", day: e.day, events: persisted, clock: clock)
        #expect(restored.state.currentRest(now: restored.now)?.remainingSeconds == 20)
        #expect(restored.state.totalSeconds(now: restored.now) == 45)
        #expect(restored.state.currentStep?.ref.setIndex == 1)
    }

    @Test func manualWallClockChangeDoesNotAffectDurationsWithinBoot() {
        let clock = ManualClock()
        var e = Fixtures.engine(clock: clock)
        e.start()
        clock.advance(100)
        clock.shiftWallClock(3600)    // user moves clock +1h
        #expect(e.state.totalSeconds(now: e.now) == 100)
    }

    @Test func rebootFallsBackToWallClock() {
        let clock = ManualClock()
        var e = Fixtures.engine(clock: clock)
        e.start()
        clock.advance(100)
        e.completeSet(SetResult(reps: 12))   // rest 45 at t=100
        clock.reboot(downtime: 30, newBootID: "boot-2")
        let restored = WorkoutEngine(sessionID: e.sessionID, deviceID: "phone", day: e.day, events: e.events, clock: clock)
        #expect(restored.state.totalSeconds(now: restored.now) == 130)
        #expect(restored.state.currentRest(now: restored.now)?.remainingSeconds == 15)
    }
}

@Suite("Multi-device merge")
struct MergeTests {
    @Test func duplicatesAreIgnored() {
        var e = Fixtures.engine()
        e.start()
        e.completeSet(SetResult(reps: 12))
        let snapshot = e.events
        #expect(e.merge(snapshot).isEmpty)
        let doubled = SessionState(day: e.day, events: snapshot + snapshot)
        #expect(doubled.progress == e.state.progress)
    }

    @Test func anyDeliveryOrderConverges() {
        let clock = ManualClock()
        let sid = UUID()
        var phone = Fixtures.engine(clock: clock, device: "phone", sessionID: sid)
        phone.start()
        clock.advance(30)
        phone.completeSet(SetResult(reps: 12, weightKg: 12))

        // Watch receives phone events, then goes offline and logs on its own.
        var watch = Fixtures.engine(clock: clock, device: "watch", sessionID: sid)
        watch.merge(phone.events)
        clock.advance(60)
        watch.completeSet(SetResult(reps: 12, weightKg: 12))
        clock.advance(60)
        watch.completeSet(SetResult(reps: 10, weightKg: 14))
        // Meanwhile phone (offline) edits set 1 weight.
        phone.editSet(SetRef(plannedExerciseID: Fixtures.fly.id, setIndex: 0), result: SetResult(reps: 12, weightKg: 12.5))

        let all = phone.events + watch.events
        let reference = SessionState(day: Fixtures.day, events: all)
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let shuffled = (all + all.prefix(3)).shuffled(using: &rng)
            let s = SessionState(day: Fixtures.day, events: shuffled)
            #expect(s.entries == reference.entries)
            #expect(s.progress == reference.progress)
        }
        #expect(reference.progress.setsCompleted == 3)
        #expect(reference.result(for: SetRef(plannedExerciseID: Fixtures.fly.id, setIndex: 2))?.weightKg == 14)
    }

    @Test func lamportAdvancesPastMergedEvents() {
        var phone = Fixtures.engine(device: "phone")
        phone.start()
        phone.completeSet(SetResult(reps: 12))
        var watch = Fixtures.engine(device: "watch")
        watch.merge(phone.events)
        let new = watch.completeSet(SetResult(reps: 12))
        #expect(new.first!.lamport > phone.events.map(\.lamport).max()!)
    }
}

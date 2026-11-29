import Foundation
import HealthKit
import Observation

/// Runs an HKWorkoutSession while a workout is active on the watch.
///
/// Why: without a workout session watchOS suspends the app soon after the wrist drops, so the rest-end
/// haptic would fire late or not at all. The session also gives live heart rate.
/// Saving the finished workout to Apple Health is optional (discarded otherwise).
@Observable
@MainActor
final class HealthWorkoutManager: NSObject {
    private let store = HKHealthStore()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?

    private(set) var heartRate: Double?
    private(set) var isRunning = false
    private(set) var authorizationDenied = false

    private let heartRateType = HKQuantityType(.heartRate)
    private let energyType = HKQuantityType(.activeEnergyBurned)

    func requestAuthorization() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        do {
            try await store.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [heartRateType, energyType])
            let status = store.authorizationStatus(for: HKObjectType.workoutType())
            authorizationDenied = status == .sharingDenied
            return status == .sharingAuthorized
        } catch {
            return false
        }
    }

    /// Starts (or recovers after a relaunch) the workout session. Safe to call repeatedly.
    func start(at date: Date) async {
        guard session == nil else { return }
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "skipHealth") { return }   // simulator screenshots
        #endif
        if let recovered = try? await store.recoverActiveWorkoutSession() {
            attach(recovered)
            isRunning = true
            return
        }
        guard await requestAuthorization() else { return }
        let config = HKWorkoutConfiguration()
        config.activityType = .traditionalStrengthTraining
        config.locationType = .indoor
        do {
            let newSession = try HKWorkoutSession(healthStore: store, configuration: config)
            let newBuilder = newSession.associatedWorkoutBuilder()
            newBuilder.dataSource = HKLiveWorkoutDataSource(healthStore: store, workoutConfiguration: config)
            attach(newSession)
            newSession.startActivity(with: date)
            try await newBuilder.beginCollection(at: date)
            isRunning = true
        } catch {
            session = nil
            builder = nil
        }
    }

    private func attach(_ s: HKWorkoutSession) {
        session = s
        builder = s.associatedWorkoutBuilder()
        s.delegate = self
        builder?.delegate = self
    }

    func pause() { session?.pause() }
    func resume() { session?.resume() }

    /// Ends the session; saves to Health only if `save` is true.
    func end(at date: Date, save: Bool) async {
        guard let session, let builder else { return }
        session.end()
        do {
            try await builder.endCollection(at: date)
            if save { _ = try await builder.finishWorkout() } else { builder.discardWorkout() }
        } catch {}
        self.session = nil
        self.builder = nil
        isRunning = false
        heartRate = nil
    }
}

extension HealthWorkoutManager: HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {}

    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let bpm = workoutBuilder.statistics(for: HKQuantityType(.heartRate))?
            .mostRecentQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        guard let bpm else { return }
        Task { @MainActor in self.heartRate = bpm }
    }
}

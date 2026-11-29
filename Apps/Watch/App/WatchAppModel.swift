import Foundation
import Observation
import UserNotifications
import GymDomain
import GymCore
import GymPersistence
import GymSync

/// Watch composition root: local store, link to the phone, and the active workout.
@Observable
@MainActor
final class WatchAppModel {
    let repository: GymRepository
    let locator: MediaLocator
    let settings: AppSettings
    let clock: any WorkoutClock = SystemWorkoutClock()
    let health = HealthWorkoutManager()
    let link = WatchLink.shared
    let deviceID: String

    var activeWorkout: WatchWorkoutModel?
    private(set) var dataVersion = 0
    var saveToHealth: Bool { didSet { UserDefaults.standard.set(saveToHealth, forKey: "saveToHealth") } }
    var preferences: WorkoutPreferences

    init() {
        let container = try! GymStoreFactory.makeContainer()
        repository = GymRepository(container: container)
        locator = (try? MediaLocator.live()) ?? MediaLocator(bundledDirectory: nil, importedDirectory: FileManager.default.temporaryDirectory)
        settings = AppSettings()
        saveToHealth = UserDefaults.standard.object(forKey: "saveToHealth") as? Bool ?? true
        preferences = (UserDefaults.standard.data(forKey: "preferences")).flatMap { try? JSONDecoder().decode(WorkoutPreferences.self, from: $0) } ?? .init()
        if let id = UserDefaults.standard.string(forKey: "deviceID") {
            deviceID = id
        } else {
            deviceID = "watch-" + UUID().uuidString.prefix(8)
            UserDefaults.standard.set(deviceID, forKey: "deviceID")
        }

        link.onEnvelope = { [weak self] in self?.handle($0) }
        link.onThumbnail = { [weak self] name, url in self?.storeThumbnail(name: name, from: url) }
        link.onStateChange = { [weak self] in self?.linkStateChanged() }
        link.activate()

        if let session = try? repository.unfinishedSession() {
            activeWorkout = try? WatchWorkoutModel(resuming: session, app: self)
        }
        #if DEBUG
        let args = UserDefaults.standard
        if args.bool(forKey: "startWorkout"), activeWorkout == nil, let plan = activePlan, let day = nextDay(in: plan) {
            startWorkout(plan: plan, day: day)
        }
        if args.bool(forKey: "skipWarmup"), let step = activeWorkout?.currentStep, step.isActivity { activeWorkout?.skipExercise() }
        for _ in 0..<args.integer(forKey: "completeSets") { activeWorkout?.completeSet() }
        #endif
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "skipNotificationPrompt") { return }   // simulator screenshots
        #endif
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    var activePlan: WorkoutPlan? { _ = dataVersion; return try? repository.activePlan() }

    func nextDay(in plan: WorkoutPlan) -> PlanDay? {
        guard !plan.days.isEmpty else { return nil }
        let last = (try? repository.finishedSessions())?.first { $0.planID == plan.id }
        guard let id = last?.planDayID, let i = plan.days.firstIndex(where: { $0.id == id }) else { return plan.days.first }
        return plan.days[(i + 1) % plan.days.count]
    }

    func startWorkout(plan: WorkoutPlan, day: PlanDay) {
        guard activeWorkout == nil else { return }
        activeWorkout = try? WatchWorkoutModel(starting: plan, day: day, app: self)
    }

    func workoutEnded() {
        activeWorkout = nil
        dataVersion += 1
    }

    // MARK: Sync

    /// Sends new events now, and remembers the session until the link is up so nothing is lost if the app
    /// is killed before WatchConnectivity activates. Re-sending is harmless (events are deduplicated by id).
    func send(_ batch: SessionSyncBatch) {
        let id = batch.session.id
        markUnsynced(id)
        link.send(SyncEnvelope(.session(batch))) { Task { @MainActor [weak self] in self?.clearUnsynced(id) } }
    }

    private func markUnsynced(_ id: UUID) {
        var ids = Set(UserDefaults.standard.stringArray(forKey: "unsyncedSessions") ?? [])
        ids.insert(id.uuidString)
        UserDefaults.standard.set(Array(ids), forKey: "unsyncedSessions")
    }

    private func clearUnsynced(_ id: UUID) {
        var ids = Set(UserDefaults.standard.stringArray(forKey: "unsyncedSessions") ?? [])
        ids.remove(id.uuidString)
        UserDefaults.standard.set(Array(ids), forKey: "unsyncedSessions")
    }

    private func linkStateChanged() {
        guard link.isActivated else { return }
        for idString in UserDefaults.standard.stringArray(forKey: "unsyncedSessions") ?? [] {
            guard let id = UUID(uuidString: idString), let session = try? repository.session(id: id),
                  let events = try? repository.events(sessionID: id) else { continue }
            link.send(SyncEnvelope(.session(SessionSyncBatch(session: session, events: events)))) {
                Task { @MainActor [weak self] in self?.clearUnsynced(id) }
            }
        }
        if (try? repository.plans().isEmpty) ?? true { link.send(SyncEnvelope(.requestBundle)) }
    }

    private func handle(_ envelope: SyncEnvelope) {
        switch envelope.payload {
        case .planBundle(let bundle):
            try? SyncApplier.apply(bundle, to: repository)
            settings.language = bundle.language
            preferences = bundle.preferences
            saveToHealth = bundle.saveWorkoutsToHealth
            UserDefaults.standard.set(try? JSONEncoder().encode(bundle.preferences), forKey: "preferences")
            dataVersion += 1
        case .session(let batch):
            guard let result = try? SyncApplier.apply(batch, to: repository) else { return }
            if let active = activeWorkout, active.session.id == result.sessionID {
                active.merge(result.newEvents)
            } else if activeWorkout == nil, result.status == .active || result.status == .paused,
                      let session = try? repository.session(id: result.sessionID) {
                // Workout started on the phone: follow it here too.
                activeWorkout = try? WatchWorkoutModel(resuming: session, app: self)
            }
            dataVersion += 1
        case .requestBundle:
            break
        }
    }

    private func storeThumbnail(name: String, from url: URL) {
        let target = locator.importedDirectory.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: target)
        try? FileManager.default.moveItem(at: url, to: target)
        dataVersion += 1
    }
}

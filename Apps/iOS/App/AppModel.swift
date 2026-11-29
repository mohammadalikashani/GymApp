import Foundation
import Observation
import SwiftData
import GymDomain
import GymCore
import GymPersistence

/// Composition root: owns the repository, media locator, settings and the active workout.
@Observable
@MainActor
final class AppModel {
    let repository: GymRepository
    let locator: MediaLocator
    let settings: AppSettings
    let clock: any WorkoutClock
    let deviceID: String

    var activeWorkout: ActiveWorkoutModel?
    private(set) var watch: WatchSync?
    var isWorkoutPresented = false
    /// Bumped after any data change so list screens reload.
    private(set) var dataVersion = 0
    var lastError: String?

    init(repository: GymRepository, locator: MediaLocator, settings: AppSettings, clock: any WorkoutClock = SystemWorkoutClock()) {
        self.repository = repository
        self.locator = locator
        self.settings = settings
        self.clock = clock
        let key = "deviceID"
        if let id = UserDefaults.standard.string(forKey: key) {
            deviceID = id
        } else {
            let id = "phone-" + UUID().uuidString.prefix(8)
            UserDefaults.standard.set(id, forKey: key)
            deviceID = id
        }
    }

    static func live() -> AppModel {
        do {
            let container = try GymStoreFactory.makeContainer()
            let model = AppModel(repository: GymRepository(container: container), locator: try MediaLocator.live(), settings: AppSettings())
            model.bootstrap()
            #if DEBUG
            model.applyDebugLaunchArguments()
            #endif
            return model
        } catch {
            fatalError("Could not open the local database: \(error)")
        }
    }

    static func preview() -> AppModel {
        let container = try! GymStoreFactory.makeContainer(inMemory: true)
        let model = AppModel(repository: GymRepository(container: container),
                             locator: MediaLocator(bundledDirectory: Bundle.main.url(forResource: "SeedLibrary", withExtension: nil),
                                                   importedDirectory: FileManager.default.temporaryDirectory),
                             settings: AppSettings(defaults: UserDefaults(suiteName: "preview")!))
        model.bootstrap()
        return model
    }

    /// First-launch seeding and crash/reboot recovery.
    func bootstrap() {
        if watch == nil { watch = WatchSync(app: self) }
        RestSound.installNotificationSound()
        perform {
            if let url = Bundle.main.url(forResource: "library", withExtension: "json", subdirectory: "SeedLibrary") {
                try repository.importSeed(SeedLibrary(libraryJSON: Data(contentsOf: url)))
            }
            if let session = try repository.unfinishedSession() {
                activeWorkout = try ActiveWorkoutModel(resuming: session, app: self)
            }
        }
    }

    func dataChanged() {
        dataVersion += 1
        watch?.scheduleBundle()
    }

    func deleteWorkout(id: UUID) {
        perform { try repository.deleteSession(id: id) }
        dataChanged()
    }

    @discardableResult
    func deleteAllHistory() -> Int {
        var count = 0
        perform { count = try repository.deleteAllHistory() }
        dataChanged()
        return count
    }

    enum PlanImportResult: Equatable { case imported(UUID), unknownExercises(Int), invalid }

    /// Imports a plan file (PlanBundle JSON). The plan arrives as a draft unless `activate` is set.
    @discardableResult
    func importPlan(data: Data, activate: Bool = false) -> PlanImportResult {
        guard var bundle = try? JSONDecoder().decode(PlanBundle.self, from: data) else { return .invalid }
        do {
            let known = try repository.exercisesByID()
            for ex in bundle.exercises where known[ex.id] == nil { try repository.save(ex) }
            let all = try repository.exercisesByID()
            let missing = Set(bundle.plan.days.flatMap { $0.blocks.flatMap { $0.exercises.map(\.exerciseID) } }).subtracting(all.keys)
            guard missing.isEmpty else { return .unknownExercises(missing.count) }
            if let existing = try repository.plan(id: bundle.plan.id) {
                // Re-importing the same plan updates it in place. Past workouts keep their own snapshot.
                bundle.plan.status = existing.status
                bundle.plan.createdAt = existing.createdAt
            } else {
                bundle.plan.status = .draft
            }
            try repository.save(bundle.plan)
            if activate { try repository.activate(planID: bundle.plan.id) }
            dataChanged()
            return .imported(bundle.plan.id)
        } catch {
            lastError = String(describing: error)
            return .invalid
        }
    }

    #if DEBUG
    /// Launch arguments for simulator screenshots / UI tests:
    /// -uiLanguage fa|en, -importPlanFile <path>, -startWorkout, -completeSets <n>
    func applyDebugLaunchArguments() {
        let args = UserDefaults.standard
        if let lang = args.string(forKey: "uiLanguage").flatMap(AppLanguage.init(rawValue:)) { settings.language = lang }
        if let path = args.string(forKey: "importPlanFile"), let data = FileManager.default.contents(atPath: path),
           (try? repository.activePlan()) == nil {
            importPlan(data: data, activate: true)
        }
        if args.bool(forKey: "startWorkout"), activeWorkout == nil, let plan = try? repository.activePlan(), let day = nextDay(in: plan) {
            startWorkout(plan: plan, day: day)
        }
        if args.bool(forKey: "startWorkout") { isWorkoutPresented = activeWorkout != nil }
        for _ in 0..<args.integer(forKey: "skipExercises") { activeWorkout?.skipExercise() }
        for _ in 0..<args.integer(forKey: "completeSets") { activeWorkout?.completeSet() }
        if args.bool(forKey: "startTimer") { activeWorkout?.startTimer() }
    }
    #endif

    /// Runs a throwing data operation, surfacing failures instead of crashing.
    func perform(_ work: () throws -> Void) {
        do { try work() } catch { lastError = String(describing: error) }
    }

    // MARK: Workouts

    func startWorkout(plan: WorkoutPlan, day: PlanDay) {
        guard activeWorkout == nil else { isWorkoutPresented = true; return }
        perform {
            activeWorkout = try ActiveWorkoutModel(starting: plan, day: day, app: self)
            isWorkoutPresented = true
        }
    }

    func workoutEnded() {
        activeWorkout = nil
        isWorkoutPresented = false
        dataChanged()
    }

    /// Next day in the rotation: the day after the most recently finished one in this plan.
    func nextDay(in plan: WorkoutPlan) -> PlanDay? {
        guard !plan.days.isEmpty else { return nil }
        let last = (try? repository.finishedSessions())?.first { $0.planID == plan.id }
        guard let lastDayID = last?.planDayID, let i = plan.days.firstIndex(where: { $0.id == lastDayID }) else {
            return plan.days.first
        }
        return plan.days[(i + 1) % plan.days.count]
    }
}

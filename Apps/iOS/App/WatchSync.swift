import Foundation
import ImageIO
import UniformTypeIdentifiers
import GymDomain
import GymCore
import GymPersistence
import GymSync
import OSLog

/// Phone side of the watch link: keeps the watch's copy of plans current and relays workout events.
@MainActor
final class WatchSync {
    private unowned let app: AppModel
    private let link = WatchLink.shared
    private let defaults = UserDefaults.standard
    private var pendingBundle: Task<Void, Never>?

    init(app: AppModel) {
        self.app = app
        link.onEnvelope = { [weak self] in self?.handle($0) }
        link.onStateChange = { [weak self] in self?.scheduleBundle(); self?.resendUnsynced() }
        link.activate()
    }

    var isWatchAppInstalled: Bool { link.isWatchAppInstalled }
    var lastSentAt: Date? { defaults.object(forKey: "watchBundleSentAt") as? Date }

    // MARK: Outgoing

    func send(_ batch: SessionSyncBatch) {
        let id = batch.session.id
        setUnsynced(id, true)
        link.send(SyncEnvelope(.session(batch))) { Task { @MainActor [weak self] in self?.setUnsynced(id, false) } }
    }

    private func setUnsynced(_ id: UUID, _ value: Bool) {
        var ids = Set(defaults.stringArray(forKey: "unsyncedSessions") ?? [])
        if value { ids.insert(id.uuidString) } else { ids.remove(id.uuidString) }
        defaults.set(Array(ids), forKey: "unsyncedSessions")
    }

    /// When the watch becomes reachable: resend full event lists it has not acknowledged yet.
    private func resendUnsynced() {
        guard link.isActivated, link.isReachable else { return }
        for idString in defaults.stringArray(forKey: "unsyncedSessions") ?? [] {
            guard let id = UUID(uuidString: idString), let session = try? app.repository.session(id: id),
                  let events = try? app.repository.events(sessionID: id) else { continue }
            link.send(SyncEnvelope(.session(SessionSyncBatch(session: session, events: events)))) {
                Task { @MainActor [weak self] in self?.setUnsynced(id, false) }
            }
        }
    }

    /// Debounced: plan edits often come in bursts.
    func scheduleBundle(force: Bool = false) {
        pendingBundle?.cancel()
        pendingBundle = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.sendBundle(force: force)
        }
    }

    func sendBundle(force: Bool, requestedByWatch: Bool = false) {
        guard link.isActivated, link.isWatchAppInstalled || requestedByWatch, let bundle = try? makeBundle() else { return }
        if force { defaults.removeObject(forKey: "watchThumbsSent") }
        guard force || bundle.fingerprint != defaults.string(forKey: "watchBundleFingerprint") else { return }
        do {
            try link.sendBundle(SyncEnvelope(.planBundle(bundle)))
            defaults.set(bundle.fingerprint, forKey: "watchBundleFingerprint")
            defaults.set(Date(), forKey: "watchBundleSentAt")
            sendThumbnails(bundle.media)
        } catch {
            app.lastError = String(describing: error)
        }
    }

    private func makeBundle() throws -> PlanSyncBundle {
        let repo = app.repository
        let plans = try repo.plans(includeArchived: false)
        let all = try repo.exercisesByID()
        let ids = Set(plans.flatMap { $0.days.flatMap { $0.blocks.flatMap { b in b.exercises.map(\.exerciseID) + [b.activity?.linkedExerciseID].compactMap { $0 } } } })
        var exercises: [Exercise] = []
        var media: [MediaAsset] = []
        for id in ids.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard var ex = all[id] else { continue }
            if let mediaID = ex.mediaIDs.first, let asset = try repo.media(id: mediaID) {
                media.append(MediaAsset(id: asset.id, kind: .image, fileNames: [Self.thumbName(asset.id)],
                                        thumbnailFileName: Self.thumbName(asset.id), sha256: "", byteSize: 0, source: .imported))
                ex.mediaIDs = [asset.id]
            } else {
                ex.mediaIDs = []
            }
            // The watch shows names only; keep the payload small.
            ex.instructions = .init()
            ex.commonMistakes = .init()
            exercises.append(ex)
        }
        let s = app.settings
        return PlanSyncBundle(plans: plans, exercises: exercises, media: media, preferences: s.workoutPreferences,
                              language: s.language, saveWorkoutsToHealth: s.saveWorkoutsToHealth)
    }

    private static func thumbName(_ id: UUID) -> String { "w-\(id.uuidString).jpg" }

    /// Small JPEGs (160 px) made from each exercise's first frame; sent once per media item.
    private func sendThumbnails(_ media: [MediaAsset]) {
        var sent = Set(defaults.stringArray(forKey: "watchThumbsSent") ?? [])
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("watch-thumbs", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        for asset in media where !sent.contains(asset.id.uuidString) {
            guard let original = try? app.repository.media(id: asset.id), let src = app.locator.thumbnailURL(for: original),
                  let image = Self.downscale(src, maxPixel: 160) else { continue }
            let url = dir.appendingPathComponent(Self.thumbName(asset.id))
            guard Self.writeJPEG(image, to: url) else { continue }
            link.sendThumbnail(at: url, name: Self.thumbName(asset.id))
            sent.insert(asset.id.uuidString)
        }
        defaults.set(Array(sent), forKey: "watchThumbsSent")
    }

    private static func downscale(_ url: URL, maxPixel: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                        kCGImageSourceThumbnailMaxPixelSize: maxPixel,
                                        kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func writeJPEG(_ image: CGImage, to url: URL) -> Bool {
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return false }
        CGImageDestinationAddImage(dest, image, [kCGImageDestinationLossyCompressionQuality: 0.75] as CFDictionary)
        return CGImageDestinationFinalize(dest)
    }

    // MARK: Incoming

    private func handle(_ envelope: SyncEnvelope) {
        switch envelope.payload {
        case .requestBundle:
            sendBundle(force: true, requestedByWatch: true)
        case .session(let batch):
            Logger(subsystem: "io.github.mohammadalikashani.gym", category: "sync")
                .info("phone applying \(batch.events.count) events for \(batch.session.id, privacy: .public)")
            app.perform {
                let result = try SyncApplier.apply(batch, to: app.repository)
                if let active = app.activeWorkout, active.session.id == result.sessionID {
                    active.merge(result.newEvents)
                } else if app.activeWorkout == nil, result.status == .active || result.status == .paused,
                          let session = try app.repository.session(id: result.sessionID) {
                    // Started on the watch: show it here too (minimised; the Today card offers Resume).
                    app.activeWorkout = try ActiveWorkoutModel(resuming: session, app: app)
                }
            }
            app.dataChanged()
        case .planBundle:
            break   // the phone is the source of plans
        }
    }
}

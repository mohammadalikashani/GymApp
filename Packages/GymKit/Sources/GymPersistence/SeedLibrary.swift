import Foundation
import GymDomain

/// The bundled starter library (tools/build_seed.py → SeedLibrary/library.json + frame images).
public struct SeedLibrary: Sendable {
    struct Entry: Decodable {
        var id: UUID
        var mediaID: UUID?
        var slug: String
        var name: LocalizedText
        var aliases: [String]
        var primary: [String]
        var secondary: [String]
        var equipment: [String]
        var instructions: LocalizedText
        var commonMistakes: LocalizedText?
        var frames: [String]
        var tracking: String?
        var mediaNote: String?
        var attribution: String?
    }

    let entries: [Entry]

    public init(libraryJSON: Data) throws {
        entries = try JSONDecoder().decode([Entry].self, from: libraryJSON)
    }

    public var count: Int { entries.count }

    /// Domain values for every seed exercise and its media.
    public func materialize() -> [(Exercise, MediaAsset?)] {
        entries.map { e in
            let media = e.mediaID.map { id in
                MediaAsset(id: id, kind: e.frames.count > 1 ? .imageSequence : .image, fileNames: e.frames,
                           thumbnailFileName: e.frames.first, sha256: "", byteSize: 0, source: .bundled,
                           attribution: [e.attribution, e.mediaNote].compactMap { $0 }.joined(separator: " · "))
            }
            let exercise = Exercise(
                id: e.id, name: e.name, aliases: e.aliases,
                primaryMuscles: e.primary.compactMap(MuscleGroup.init(rawValue:)),
                secondaryMuscles: e.secondary.compactMap(MuscleGroup.init(rawValue:)),
                equipment: e.equipment.compactMap(Equipment.init(rawValue:)),
                instructions: e.instructions,
                commonMistakes: e.commonMistakes ?? .init(),
                mediaIDs: media.map { [$0.id] } ?? [],
                trackingMode: e.tracking.flatMap(TrackingMode.init(rawValue:)),
                isCustom: false)
            return (exercise, media)
        }
    }
}

extension GymRepository {
    /// Inserts seed exercises that are not in the store yet, and fills text fields that are still empty on
    /// existing seed exercises (e.g. Persian instructions added in a later app version).
    /// Never overwrites anything the user has written. Returns the number of exercises inserted.
    @discardableResult
    public func importSeed(_ seed: SeedLibrary) throws -> Int {
        var inserted = 0
        for (seedExercise, media) in seed.materialize() {
            guard var existing = try self.exercise(id: seedExercise.id) else {
                if let media { try save(media) }
                try save(seedExercise)
                inserted += 1
                continue
            }
            var changed = false
            func fill(_ field: WritableKeyPath<Exercise, String>) {
                if existing[keyPath: field].isEmpty && !seedExercise[keyPath: field].isEmpty {
                    existing[keyPath: field] = seedExercise[keyPath: field]
                    changed = true
                }
            }
            fill(\.instructions.en); fill(\.instructions.fa)
            fill(\.commonMistakes.en); fill(\.commonMistakes.fa)
            if existing.trackingMode == nil, let mode = seedExercise.trackingMode { existing.trackingMode = mode; changed = true }
            if changed { try save(existing) }
        }
        return inserted
    }
}

/// Resolves media files on disk. Bundled media lives in the app bundle; imported media in Application Support.
public struct MediaLocator: Sendable {
    public let bundledDirectory: URL?
    public let importedDirectory: URL

    public init(bundledDirectory: URL?, importedDirectory: URL) {
        self.bundledDirectory = bundledDirectory
        self.importedDirectory = importedDirectory
    }

    public static func live(bundle: Bundle = .main) throws -> MediaLocator {
        let imported = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: imported, withIntermediateDirectories: true)
        return MediaLocator(bundledDirectory: bundle.url(forResource: "SeedLibrary", withExtension: nil), importedDirectory: imported)
    }

    private func directory(for asset: MediaAsset) -> URL? {
        if case .bundled = asset.source { return bundledDirectory }
        return importedDirectory
    }

    /// Local file URLs for the asset's frames/video. Always `file://`: the workout path never loads remote media.
    public func urls(for asset: MediaAsset) -> [URL] {
        guard let dir = directory(for: asset) else { return [] }
        return asset.fileNames.map { dir.appendingPathComponent($0) }
    }

    public func thumbnailURL(for asset: MediaAsset) -> URL? {
        guard let name = asset.thumbnailFileName ?? asset.fileNames.first, let dir = directory(for: asset) else { return nil }
        return dir.appendingPathComponent(name)
    }

    /// Offline readiness: every file exists and is non-empty.
    public func state(of asset: MediaAsset) -> MediaState {
        let urls = urls(for: asset)
        guard !urls.isEmpty else { return .missing }
        for url in urls {
            guard let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64 else { return .missing }
            if size == 0 { return .corrupt }
        }
        return .ready
    }

    /// Bytes used by imported media (bundled media is part of the app).
    public func importedBytes() -> Int64 {
        let files = (try? FileManager.default.contentsOfDirectory(at: importedDirectory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
}

/// Which exercises of a plan are ready to use offline.
public struct OfflineReadiness: Sendable, Equatable {
    public var exercisesTotal: Int
    public var exercisesWithMedia: Int
    public var missingMedia: [UUID]   // exercise IDs whose media is listed but not on disk
    public var noMedia: [UUID]        // exercise IDs that have no demo at all

    public var isReady: Bool { missingMedia.isEmpty }

    @MainActor
    public static func check(plan: WorkoutPlan, repository: GymRepository, locator: MediaLocator) throws -> OfflineReadiness {
        let ids = Set(plan.days.flatMap { $0.blocks.flatMap { b in b.exercises.map(\.exerciseID) + [b.activity?.linkedExerciseID].compactMap { $0 } } })
        var withMedia = 0
        var missing: [UUID] = [], none: [UUID] = []
        for id in ids.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard let ex = try repository.exercise(id: id), let mediaID = ex.mediaIDs.first else { none.append(id); continue }
            guard let asset = try repository.media(id: mediaID), locator.state(of: asset) == .ready else { missing.append(id); continue }
            withMedia += 1
        }
        return OfflineReadiness(exercisesTotal: ids.count, exercisesWithMedia: withMedia, missingMedia: missing, noMedia: none)
    }
}

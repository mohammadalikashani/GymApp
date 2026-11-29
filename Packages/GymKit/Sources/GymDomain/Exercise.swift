import Foundation

/// Text that exists in both app languages. Either side may be empty (e.g. a custom exercise named only in Persian).
public struct LocalizedText: Codable, Hashable, Sendable {
    public var en: String
    public var fa: String

    public init(en: String = "", fa: String = "") {
        self.en = en
        self.fa = fa
    }

    /// The text in `language`, falling back to the other language when that side is empty.
    public func resolved(_ language: AppLanguage) -> String {
        switch language {
        case .english: en.isEmpty ? fa : en
        case .persian: fa.isEmpty ? en : fa
        }
    }

    public var isEmpty: Bool { en.isEmpty && fa.isEmpty }
}

public enum AppLanguage: String, Codable, Sendable, CaseIterable {
    case english = "en"
    case persian = "fa"

    public var isRightToLeft: Bool { self == .persian }
}

public enum MuscleGroup: String, Codable, Hashable, Sendable, CaseIterable {
    case chest, upperChest, frontDelts, sideDelts, rearDelts
    case lats, upperBack, lowerBack, traps
    case biceps, triceps, forearms
    case abs, obliques
    case quads, hamstrings, glutes, abductors, adductors, calves
    case cardio, fullBody
}

public enum Equipment: String, Codable, Hashable, Sendable, CaseIterable {
    case machine, cable, dumbbell, barbell, smithMachine, plate, bodyweight
    case bench, band, kettlebell, cardioMachine, other
}

/// How sets of an exercise are measured. nil = weight × reps (the default for older data).
public enum TrackingMode: String, Codable, Hashable, Sendable {
    case weightAndReps
    /// Holds and timed moves (plank, bird-dog…): a Start/Done timer records seconds.
    case time
}

public struct Exercise: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var name: LocalizedText
    /// Alternative spellings / names used for search and PDF matching (any language).
    public var aliases: [String]
    public var primaryMuscles: [MuscleGroup]
    public var secondaryMuscles: [MuscleGroup]
    public var equipment: [Equipment]
    public var instructions: LocalizedText
    public var commonMistakes: LocalizedText
    public var defaultSets: Int?
    public var defaultTarget: RepTarget?
    public var defaultRest: RestPrescription?
    /// Ordered demo media; the first is shown by default.
    public var mediaIDs: [UUID]
    public var trackingMode: TrackingMode?
    public var isCustom: Bool
    public var archivedAt: Date?

    public init(
        id: UUID = UUID(),
        name: LocalizedText,
        aliases: [String] = [],
        primaryMuscles: [MuscleGroup] = [],
        secondaryMuscles: [MuscleGroup] = [],
        equipment: [Equipment] = [],
        instructions: LocalizedText = .init(),
        commonMistakes: LocalizedText = .init(),
        defaultSets: Int? = nil,
        defaultTarget: RepTarget? = nil,
        defaultRest: RestPrescription? = nil,
        mediaIDs: [UUID] = [],
        trackingMode: TrackingMode? = nil,
        isCustom: Bool = false,
        archivedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.aliases = aliases
        self.primaryMuscles = primaryMuscles
        self.secondaryMuscles = secondaryMuscles
        self.equipment = equipment
        self.instructions = instructions
        self.commonMistakes = commonMistakes
        self.defaultSets = defaultSets
        self.defaultTarget = defaultTarget
        self.defaultRest = defaultRest
        self.mediaIDs = mediaIDs
        self.trackingMode = trackingMode
        self.isCustom = isCustom
        self.archivedAt = archivedAt
    }
}

extension Exercise {
    public var isTimed: Bool { trackingMode == .time }
}

public enum MediaKind: String, Codable, Sendable {
    /// Looping video (GIFs are transcoded to this).
    case video
    /// Still images played as a frame sequence (e.g. start/end position photos).
    case imageSequence
    case image
}

public enum MediaState: String, Codable, Sendable {
    case ready, missing, corrupt
}

public struct MediaAsset: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var kind: MediaKind
    /// File names relative to the media directory. One entry for video/image, N frames for imageSequence.
    public var fileNames: [String]
    public var thumbnailFileName: String?
    public var sha256: String
    public var byteSize: Int64
    public var source: Source
    public var attribution: String?

    public enum Source: Codable, Hashable, Sendable {
        case bundled
        case imported
        case downloaded(URL)
    }

    public init(
        id: UUID = UUID(),
        kind: MediaKind,
        fileNames: [String],
        thumbnailFileName: String? = nil,
        sha256: String,
        byteSize: Int64,
        source: Source,
        attribution: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.fileNames = fileNames
        self.thumbnailFileName = thumbnailFileName
        self.sha256 = sha256
        self.byteSize = byteSize
        self.source = source
        self.attribution = attribution
    }
}

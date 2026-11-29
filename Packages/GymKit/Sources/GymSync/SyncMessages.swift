import Foundation
import GymDomain
import GymCore

/// Everything the watch needs to run workouts on its own, sent from the phone.
public struct PlanSyncBundle: Codable, Hashable, Sendable {
    public var plans: [WorkoutPlan]
    public var exercises: [Exercise]
    /// Thumbnails prepared for the watch (`.image`, imported, one small JPEG each).
    public var media: [MediaAsset]
    public var preferences: WorkoutPreferences
    public var language: AppLanguage
    public var saveWorkoutsToHealth: Bool

    public init(plans: [WorkoutPlan], exercises: [Exercise], media: [MediaAsset], preferences: WorkoutPreferences,
                language: AppLanguage, saveWorkoutsToHealth: Bool) {
        self.plans = plans
        self.exercises = exercises
        self.media = media
        self.preferences = preferences
        self.language = language
        self.saveWorkoutsToHealth = saveWorkoutsToHealth
    }

    /// Stable fingerprint, used to skip re-sending an unchanged bundle.
    public var fingerprint: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        encoder.dateEncodingStrategy = .secondsSince1970
        var copy = self
        for i in copy.plans.indices { copy.plans[i].updatedAt = .distantPast }
        let data = (try? encoder.encode(copy)) ?? Data()
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in data { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }   // FNV-1a
        return String(hash, radix: 16)
    }
}

/// A workout's header plus some of its events. Sent in both directions after every change.
public struct SessionSyncBatch: Codable, Hashable, Sendable {
    public var session: WorkoutSession
    public var events: [SessionEvent]

    public init(session: WorkoutSession, events: [SessionEvent]) {
        self.session = session
        self.events = events
    }
}

/// Wire format. Versioned so old and new app builds can tell when they cannot understand each other.
public struct SyncEnvelope: Codable, Sendable {
    public static let currentVersion = 1

    public enum Payload: Codable, Sendable {
        case planBundle(PlanSyncBundle)
        case session(SessionSyncBatch)
        /// "Please send me your plan bundle" (watch → phone, e.g. after a fresh install).
        case requestBundle
    }

    public var version: Int
    public var payload: Payload

    public init(_ payload: Payload) {
        self.version = Self.currentVersion
        self.payload = payload
    }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    public func encoded() throws -> Data { try Self.encoder.encode(self) }

    public static func decode(_ data: Data) throws -> SyncEnvelope {
        try decoder.decode(SyncEnvelope.self, from: data)
    }
}

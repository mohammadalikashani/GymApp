import Foundation
import SwiftData

// Records store the full domain value as JSON (`payload`) plus the few scalar columns we query on.
// Rules kept for future CloudKit compatibility: no unique constraints, every property has a default,
// no required relationships, soft deletes via `deletedAt`.

public enum SchemaV1: VersionedSchema {
    public static let versionIdentifier = Schema.Version(1, 0, 0)

    public static var models: [any PersistentModel.Type] {
        [ExerciseRecord.self, MediaRecord.self, PlanRecord.self, SessionRecord.self,
         EventRecord.self, SetLogRecord.self, BodyWeightRecord.self]
    }

    @Model public final class ExerciseRecord {
        #Index<ExerciseRecord>([\.id])
        public var id: UUID = UUID()
        public var searchKey: String = ""
        public var archivedAt: Date?
        public var deletedAt: Date?
        public var updatedAt: Date = Date()
        public var payload: Data = Data()
        public init() {}
    }

    @Model public final class MediaRecord {
        #Index<MediaRecord>([\.id])
        public var id: UUID = UUID()
        public var deletedAt: Date?
        public var updatedAt: Date = Date()
        public var payload: Data = Data()
        public init() {}
    }

    @Model public final class PlanRecord {
        #Index<PlanRecord>([\.id])
        public var id: UUID = UUID()
        public var status: String = "draft"
        public var title: String = ""
        public var deletedAt: Date?
        public var updatedAt: Date = Date()
        public var payload: Data = Data()
        public init() {}
    }

    @Model public final class SessionRecord {
        #Index<SessionRecord>([\.id], [\.startedAt], [\.status])
        public var id: UUID = UUID()
        public var planID: UUID?
        public var planDayID: UUID?
        public var startedAt: Date = Date()
        public var endedAt: Date?
        public var status: String = "active"
        public var deletedAt: Date?
        public var updatedAt: Date = Date()
        public var payload: Data = Data()
        public init() {}
    }

    @Model public final class EventRecord {
        #Index<EventRecord>([\.id], [\.sessionID])
        public var id: UUID = UUID()
        public var sessionID: UUID = UUID()
        public var lamport: Int = 0
        public var wall: Date = Date()
        public var payload: Data = Data()
        public init() {}
    }

    @Model public final class SetLogRecord {
        #Index<SetLogRecord>([\.id], [\.sessionID], [\.exerciseID], [\.completedAt])
        public var id: UUID = UUID()
        public var sessionID: UUID = UUID()
        public var exerciseID: UUID = UUID()
        public var completedAt: Date = Date()
        public var status: String = "completed"
        public var weightKg: Double?
        public var reps: Int?
        public var payload: Data = Data()
        public init() {}
    }

    @Model public final class BodyWeightRecord {
        #Index<BodyWeightRecord>([\.id], [\.measuredAt])
        public var id: UUID = UUID()
        public var measuredAt: Date = Date()
        public var kilograms: Double = 0
        public var note: String = ""
        public var deletedAt: Date?
        public var updatedAt: Date = Date()
        public init() {}
    }
}

public typealias ExerciseRecord = SchemaV1.ExerciseRecord
public typealias MediaRecord = SchemaV1.MediaRecord
public typealias PlanRecord = SchemaV1.PlanRecord
public typealias SessionRecord = SchemaV1.SessionRecord
public typealias EventRecord = SchemaV1.EventRecord
public typealias SetLogRecord = SchemaV1.SetLogRecord
public typealias BodyWeightRecord = SchemaV1.BodyWeightRecord

public enum GymMigrationPlan: SchemaMigrationPlan {
    public static var schemas: [any VersionedSchema.Type] { [SchemaV1.self] }
    public static var stages: [MigrationStage] { [] }
}

public enum GymStoreFactory {
    /// The on-disk store, or an in-memory one for tests/previews.
    public static func makeContainer(inMemory: Bool = false, url: URL? = nil) throws -> ModelContainer {
        let schema = Schema(versionedSchema: SchemaV1.self)
        let config: ModelConfiguration
        if inMemory {
            config = ModelConfiguration("GymStore", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
        } else {
            let storeURL = try url ?? defaultStoreURL()
            config = ModelConfiguration("GymStore", schema: schema, url: storeURL, cloudKitDatabase: .none)
        }
        return try ModelContainer(for: schema, migrationPlan: GymMigrationPlan.self, configurations: config)
    }

    public static func defaultStoreURL() throws -> URL {
        let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            .appendingPathComponent("Store", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("main.store")
    }
}

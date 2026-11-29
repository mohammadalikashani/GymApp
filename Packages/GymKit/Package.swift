// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "GymKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v26), .watchOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "GymDomain", targets: ["GymDomain"]),
        .library(name: "GymCore", targets: ["GymCore"]),
        .library(name: "GymPersistence", targets: ["GymPersistence"]),
        .library(name: "GymSync", targets: ["GymSync"]),
    ],
    targets: [
        // Pure value types. Foundation only.
        .target(name: "GymDomain"),
        // Business logic: session reducer, timing, progression, calendar, text normalisation. No I/O.
        .target(name: "GymCore", dependencies: ["GymDomain"]),
        // SwiftData store + repositories + media file resolution. No business rules.
        .target(name: "GymPersistence", dependencies: ["GymDomain", "GymCore"]),
        // iPhone ⇄ Watch: message formats, applying received data to the local store, WatchConnectivity transport.
        .target(name: "GymSync", dependencies: ["GymDomain", "GymCore", "GymPersistence"]),

        .testTarget(name: "GymDomainTests", dependencies: ["GymDomain"]),
        .testTarget(name: "GymCoreTests", dependencies: ["GymCore", "GymDomain"]),
        .testTarget(name: "GymPersistenceTests", dependencies: ["GymPersistence", "GymCore", "GymDomain"]),
        .testTarget(name: "GymSyncTests", dependencies: ["GymSync", "GymPersistence", "GymCore", "GymDomain"]),
    ]
)

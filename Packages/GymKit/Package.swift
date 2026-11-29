// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "GymKit",
    defaultLocalization: "en",
    platforms: [.iOS(.v26), .watchOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "GymDomain", targets: ["GymDomain"]),
        .library(name: "GymCore", targets: ["GymCore"]),
    ],
    targets: [
        // Pure value types. Foundation only.
        .target(name: "GymDomain"),
        // Business logic: session reducer, timing, progression, calendar, text normalisation. No I/O.
        .target(name: "GymCore", dependencies: ["GymDomain"]),

        .testTarget(name: "GymDomainTests", dependencies: ["GymDomain"]),
        .testTarget(name: "GymCoreTests", dependencies: ["GymCore", "GymDomain"]),
    ]
)

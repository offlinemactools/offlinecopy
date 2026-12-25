// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "OfflineCopy",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "LensCore"),
        .target(name: "PrivacyKit"),
        .target(name: "CopyStore", dependencies: ["PrivacyKit"]),
        .executableTarget(name: "OfflineCopy", dependencies: ["LensCore", "PrivacyKit", "CopyStore"]),
        .executableTarget(name: "CoreChecks", dependencies: ["LensCore", "PrivacyKit"], path: "Tests/CoreChecks"),
        .executableTarget(name: "StoreChecks", dependencies: ["CopyStore", "PrivacyKit"], path: "Tests/StoreChecks"),
        .executableTarget(name: "PrivacyChecks", dependencies: ["PrivacyKit"], path: "Tests/PrivacyChecks")
    ]
)

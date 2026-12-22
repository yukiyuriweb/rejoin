// swift-tools-version:6.4
import PackageDescription

let package = Package(
    name: "Rejoin",
    platforms: [.macOS(.v27)],
    targets: [
        .executableTarget(
            name: "Rejoin",
            path: "Sources/Rejoin",
            linkerSettings: [.linkedLibrary("sqlite3")]
        )
    ]
)

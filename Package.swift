// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Tasks",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "TaskCore"),
        .executableTarget(name: "Tasks", dependencies: ["TaskCore"]),
        .testTarget(name: "TaskCoreTests", dependencies: ["TaskCore"]),
        .testTarget(name: "TasksTests", dependencies: ["Tasks", "TaskCore"]),
    ],
    swiftLanguageModes: [.v5]
)

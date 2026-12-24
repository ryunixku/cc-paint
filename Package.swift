// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Garabato",
    platforms: [.macOS(.v12)],
    targets: [
        // Hot pixel loops: brushes, flood fill, blending. Plain C so they stay fast even in debug builds.
        .target(
            name: "PixelCore",
            cSettings: [.unsafeFlags(["-O3", "-fno-math-errno", "-fno-trapping-math"])]
        ),
        // The whole app: engine, model, canvas, user interface.
        .target(name: "GarabatoKit", dependencies: ["PixelCore"]),
        // The app that ships.
        .executableTarget(name: "Garabato", dependencies: ["GarabatoKit"]),
        // Development only, never shipped: drives the real window with real mouse events.
        .executableTarget(name: "GarabatoRobot", dependencies: ["GarabatoKit"]),
        .testTarget(name: "GarabatoKitTests", dependencies: ["GarabatoKit", "PixelCore"]),
    ],
    swiftLanguageVersions: [.v5]
)

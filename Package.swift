// swift-tools-version: 6.0
// Lanes: run Claude Code for several Claude accounts side by side.
// Build with `make` (see Makefile); the app bundle is assembled by scripts/build-app.sh.
import PackageDescription

let package = Package(
    name: "Lanes",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Lanes", targets: ["Lanes"]),
    ],
    dependencies: [
        // Pinned on purpose: see AGENTS.md before changing.
        .package(url: "https://github.com/migueldeicaza/SwiftTerm", exact: "1.99.6"),
    ],
    targets: [
        // Everything that holds logic lives here, with no UI code, so it can be unit-tested.
        .target(
            name: "LanesCore",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // Keeps sessions running while Lanes is closed. Plain C: it has to stay tiny, one runs per session.
        .executableTarget(name: "lanes-keeper"),
        // What an agent that leads a project can do in Lanes: the list, how it's asked for (MCP), and the way to the running app.
        .target(
            name: "LanesTools",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // The small program that hands those tools to an agent. One runs for each such conversation.
        .executableTarget(
            name: "lanes-tools",
            dependencies: ["LanesTools"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // The SwiftUI app.
        .executableTarget(
            name: "Lanes",
            dependencies: [
                "LanesCore",
                "LanesTools",
                .product(name: "SwiftTerm", package: "SwiftTerm"),
            ],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // The app itself, with the demo's stand-in for Claude Code.
        .testTarget(
            name: "LanesTests",
            dependencies: ["Lanes", "LanesCore", "LanesTools", "lanes-tools"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "LanesCoreTests",
            dependencies: ["LanesCore", "LanesTools", "lanes-tools"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)

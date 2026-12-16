// swift-tools-version: 6.0
import PackageDescription

// `MACX_CLI_ONLY=1 swift build` is the build for macOS 11 and 12: the command line without the app, which needs 13.
let commandLineOnly = Context.environment["MACX_CLI_ONLY"] == "1"
let settings: [SwiftSetting] = commandLineOnly ? [.define("MACX_CLI_ONLY")] : []

let package = Package(
    name: "Macximesed",
    platforms: [.macOS(commandLineOnly ? .v11 : .v13)],
    products: [
        .library(name: "MacxCore", targets: ["MacxCore"]),
        .executable(name: "macx", targets: ["macx"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", exact: "1.8.2")
    ],
    targets: [
        .target(name: "MacxCore", swiftSettings: settings),
        .executableTarget(
            name: "macx",
            dependencies: [
                "MacxCore",
                .product(name: "ArgumentParser", package: "swift-argument-parser"),
            ],
            exclude: commandLineOnly ? ["App"] : [],
            swiftSettings: settings
        ),
        .testTarget(name: "MacxCoreTests", dependencies: ["MacxCore"], exclude: ["Fixtures"]),
    ]
)

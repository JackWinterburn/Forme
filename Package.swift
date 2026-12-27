// swift-tools-version: 6.0
import PackageDescription

let settings: [SwiftSetting] = [.swiftLanguageMode(.v5), .enableUpcomingFeature("BareSlashRegexLiterals")]

let package = Package(
    name: "Forme",
    // The model also builds for the Mac, so its tests run in a second without a simulator.
    platforms: [.iOS(.v18), .macCatalyst(.v18), .macOS(.v15)],
    products: [
        .library(name: "Forme", targets: ["Forme"]),
        .library(name: "FormeModel", targets: ["FormeModel"]),
    ],
    targets: [
        .target(name: "FormeModel", swiftSettings: settings),
        .target(name: "Forme", dependencies: ["FormeModel"], swiftSettings: settings),
        .testTarget(name: "FormeModelTests", dependencies: ["FormeModel"], swiftSettings: settings),
        .testTarget(name: "FormeTests", dependencies: ["Forme"], swiftSettings: settings),
    ]
)

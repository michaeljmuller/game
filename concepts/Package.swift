// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "concepts",
    platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../rules")],
    targets: [
        .executableTarget(name: "concepts", dependencies: [.product(name: "IslandRules", package: "rules")], resources: [.copy("Shaders"), .copy("Models/right-arm.json"), .copy("Models/hand.json")],
                          swiftSettings: [.unsafeFlags(["-Ounchecked"], .when(configuration: .release))])
    ]
)

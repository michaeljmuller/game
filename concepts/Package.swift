// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "concepts",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "concepts", resources: [.copy("Shaders")],
                          swiftSettings: [.unsafeFlags(["-Ounchecked"], .when(configuration: .release))])
    ]
)

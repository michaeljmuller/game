// swift-tools-version:5.9
import PackageDescription

// The rules of the game: what can be done to the world, and what happens then.
// Nothing here may import an Apple-only framework, so that a Linux server can run it later.
let package = Package(
    name: "rules",
    products: [.library(name: "IslandRules", targets: ["IslandRules"])],
    targets: [.target(name: "IslandRules"), .testTarget(name: "IslandRulesTests", dependencies: ["IslandRules"])]
)

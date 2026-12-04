// swift-tools-version: 6.0

import PackageDescription

// simyard's sample app: one library product, built by xtool (`simyard build examples/Counter`).
let package = Package(
    name: "Counter",
    platforms: [.iOS(.v17)],
    products: [.library(name: "Counter", targets: ["Counter"])],
    targets: [.target(name: "Counter")]
)

// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "BrowTracking", platforms: [.iOS(.v17)],
    products: [.library(name: "BrowTracking", targets: ["BrowTracking"])],
    targets: [.target(name: "BrowTracking"), .testTarget(name: "BrowTrackingTests", dependencies: ["BrowTracking"])])


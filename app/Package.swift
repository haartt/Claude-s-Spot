// swift-tools-version:5.10
// Claude's spot — native macOS app. Build: ./build.sh  →  ../Claude's spot.app
import PackageDescription

let package = Package(
    name: "ClaudesSpot",
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "ClaudesSpot", path: "Sources")]
)

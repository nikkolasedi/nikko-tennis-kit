// swift-tools-version:5.9
import PackageDescription

// The app itself is built by NikkoTennisKit.xcodeproj. This package compiles the
// platform-independent part (Core + Domain) on its own, so the maths, calibration
// and swing detection can be tested with `swift test` without a simulator. It also
// enforces that those folders never import UI or sensor frameworks.
let package = Package(
    name: "NikkoCore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "NikkoCore", targets: ["NikkoCore"])],
    targets: [
        .target(name: "NikkoCore", path: "NikkoTennisKit", sources: ["Core", "Domain"]),
        .testTarget(name: "NikkoCoreTests", dependencies: ["NikkoCore"], path: "Tests/CoreTests",
                    exclude: ["Fixtures"])
    ]
)

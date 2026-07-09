// swift-tools-version: 5.9
import PackageDescription

// EngagePop iOS SDK. Primary platform is iOS; macOS is declared so the package
// builds + tests on a CI runner without a simulator (UIKit-only code is guarded
// with `#if canImport(UIKit)`).
let package = Package(
    name: "EngagePop",
    platforms: [
        .iOS(.v13),
        .macOS(.v11),
        .tvOS(.v13),
    ],
    products: [
        .library(name: "EngagePop", targets: ["EngagePop"]),
    ],
    targets: [
        .target(
            name: "EngagePop",
            path: "Sources/EngagePop",
            resources: [
                // App Store privacy manifest (required-reason APIs + collected data).
                .copy("PrivacyInfo.xcprivacy"),
            ]
        ),
        .testTarget(
            name: "EngagePopTests",
            dependencies: ["EngagePop"],
            path: "Tests/EngagePopTests"
        ),
    ]
)

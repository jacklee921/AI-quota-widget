// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "AntigravityQuotaWidgetMac",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .library(
            name: "AntigravityQuotaCore",
            targets: ["AntigravityQuotaCore"]
        ),
        .executable(
            name: "AntigravityQuotaWidget",
            targets: ["AntigravityQuotaWidgetMac"]
        )
    ],
    targets: [
        .target(
            name: "AntigravityQuotaCore",
            path: "Sources/AntigravityQuotaCore"
        ),
        .executableTarget(
            name: "AntigravityQuotaWidgetMac",
            dependencies: ["AntigravityQuotaCore"],
            path: "Sources/AntigravityQuotaWidgetMac",
            linkerSettings: [
                .linkedFramework("AppKit")
            ]
        ),
        .testTarget(
            name: "AntigravityQuotaCoreTests",
            dependencies: ["AntigravityQuotaCore"],
            path: "Tests/AntigravityQuotaCoreTests"
        )
    ]
)

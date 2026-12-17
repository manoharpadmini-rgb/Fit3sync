// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Fit3HealthSync",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "Fit3HealthSyncKit",
            targets: ["Fit3HealthSyncKit"]
        )
    ],
    targets: [
        .target(
            name: "Fit3HealthSyncKit",
            path: "Fit3HealthSync",
            exclude: [
                "App/Fit3HealthSyncApp.swift",
                "App/Info.plist",
                "Resources",
                "UI"
            ]
        ),
        .testTarget(
            name: "Fit3HealthSyncTests",
            dependencies: ["Fit3HealthSyncKit"],
            path: "Tests/Fit3HealthSyncTests"
        )
    ]
)

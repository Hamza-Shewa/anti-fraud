// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "anti_fraud",
    platforms: [
        .iOS("15.0")
    ],
    products: [
        .library(name: "anti-fraud", targets: ["anti_fraud"])
    ],
    dependencies: [
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "anti_fraud",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework")
            ],
            resources: [
                // Declares the required-reason APIs the plugin uses (UserDefaults).
                .process("PrivacyInfo.xcprivacy")
            ]
        )
    ]
)

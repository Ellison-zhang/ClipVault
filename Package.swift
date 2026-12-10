// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ClipVault",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "ClipVaultCore", targets: ["ClipVaultCore"]),
        .executable(name: "ClipVault", targets: ["ClipVault"])
    ],
    targets: [
        .target(
            name: "ClipVaultCore",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CryptoKit")
            ]
        ),
        .executableTarget(
            name: "ClipVault",
            dependencies: ["ClipVaultCore"],
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Combine"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CryptoKit")
            ]
        ),
        .executableTarget(
            name: "ClipVaultCoreTests",
            dependencies: ["ClipVaultCore"],
            path: "Tests/ClipVaultCoreTests",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("AppKit"),
                .linkedFramework("Carbon"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CryptoKit")
            ]
        )
    ]
)

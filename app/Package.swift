// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Mamrot",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Mamrot", targets: ["Mamrot"])
    ],
    targets: [
        .executableTarget(
            name: "Mamrot",
            path: "Sources/Mamrot",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon")
            ]
        )
    ]
)

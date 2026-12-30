// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Chonk",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "ChonkCore", targets: ["ChonkCore"]),
        .executable(name: "Chonk", targets: ["Chonk"])
    ],
    targets: [
        .target(
            name: "ChonkCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("IOKit"),
                .linkedFramework("CoreAudio"),
                .linkedFramework("CoreMediaIO"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("LocalAuthentication"),
                .linkedFramework("Security")
            ]
        ),
        .executableTarget(
            name: "Chonk",
            dependencies: ["ChonkCore"]
        ),
        .testTarget(
            name: "ChonkTests",
            dependencies: ["ChonkCore", "Chonk"]
        )
    ]
)

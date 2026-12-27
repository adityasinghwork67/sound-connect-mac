// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SoundConnectMac",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "SoundConnectMac", targets: ["SoundConnectMac"])
    ],
    targets: [
        .executableTarget(
            name: "SoundConnectMac",
            path: "Sources/SoundConnectMac",
            linkerSettings: [
                .linkedFramework("IOBluetooth"),
                .linkedFramework("CoreBluetooth"),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI")
            ]
        )
    ]
)

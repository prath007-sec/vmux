// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Vmux",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Vmux", targets: ["VmuxApp"]),
        .executable(name: "vmux-cli", targets: ["VmuxCLI"]),
        .library(name: "VmuxProtocol", targets: ["VmuxProtocol"])
    ],
    dependencies: [
        .package(url: "https://github.com/migueldeicaza/SwiftTerm.git", from: "1.99.5")
    ],
    targets: [
        .target(
            name: "VmuxProtocol",
            path: "Sources/VmuxProtocol",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "VmuxApp",
            dependencies: [
                "VmuxProtocol",
                .product(name: "SwiftTerm", package: "SwiftTerm")
            ],
            path: "Sources/VmuxApp",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "VmuxCLI",
            dependencies: [
                "VmuxProtocol"
            ],
            path: "Sources/VmuxCLI",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "VmuxTests",
            dependencies: [
                "VmuxProtocol",
                "VmuxApp"
            ],
            path: "Tests/VmuxTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)

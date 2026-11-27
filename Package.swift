// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Colimastal",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "Colimastal", targets: ["Colimastal"])
    ],
    targets: [
        .executableTarget(
            name: "Colimastal",
            path: "Sources/Colimastal"
        ),
        .testTarget(
            name: "ColimastalTests",
            dependencies: ["Colimastal"],
            path: "Tests/ColimastalTests"
        )
    ]
)

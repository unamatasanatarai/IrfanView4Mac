// swift-tools-version: 5.7
import PackageDescription

let package = Package(
    name: "IrfanView4Mac",
    platforms: [
        .macOS(.v12)
    ],
    products: [
        .executable(
            name: "IrfanView4Mac",
            targets: ["IrfanView4Mac"]
        )
    ],
    dependencies: [],
    targets: [
        .executableTarget(
            name: "IrfanView4Mac",
            dependencies: [],
            path: "Sources/App"
        ),
        .testTarget(
            name: "AppTests",
            dependencies: ["IrfanView4Mac"],
            path: "Tests/AppTests"
        )
    ]
)

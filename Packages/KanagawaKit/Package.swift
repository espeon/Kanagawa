// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "KanagawaKit",
    platforms: [
        .iOS(.v26),
        .macOS(.v26)
    ],
    products: [
        .library(
            name: "KanagawaCore",
            targets: ["KanagawaCore"]
        ),
        .library(
            name: "KanagawaAudio",
            targets: ["KanagawaAudio"]
        ),
        .library(
            name: "KanagawaDesign",
            targets: ["KanagawaDesign"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/izumoe/SwiftyTube.git", from: "0.2.2"),
        .package(path: "../ExecuTorchMinimal")
    ],
    targets: [
        .binaryTarget(
            name: "PocketTTSFFI",
            path: "Binaries/PocketTTS.xcframework"
        ),
        .target(
            name: "KanagawaCore",
            dependencies: [
                .product(name: "SwiftyTube", package: "SwiftyTube"),
                .product(name: "executorch", package: "ExecuTorchMinimal"),
                .product(name: "backend_mlx", package: "ExecuTorchMinimal"),
                .product(name: "backend_coreml", package: "ExecuTorchMinimal"),
                "PocketTTSFFI"
            ]
        ),
        .target(
            name: "KanagawaAudio",
            dependencies: ["KanagawaCore"]
        ),
        .target(
            name: "KanagawaDesign",
            dependencies: ["KanagawaCore"],
            resources: [.process("Shaders/KanagawaShaders.metal")]
        ),
        .testTarget(
            name: "KanagawaCoreTests",
            dependencies: ["KanagawaCore"]
        ),
        .testTarget(
            name: "KanagawaAudioTests",
            dependencies: ["KanagawaAudio"]
        ),
        .testTarget(
            name: "KanagawaDesignTests",
            dependencies: ["KanagawaDesign"]
        )
    ]
)

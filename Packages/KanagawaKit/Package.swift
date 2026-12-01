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
        .package(url: "https://github.com/SwiftyMedia/SwiftyTube.git", from: "0.1.0")
    ],
    targets: [
        .target(
            name: "KanagawaCore",
            dependencies: [
                .product(name: "SwiftyTube", package: "SwiftyTube")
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

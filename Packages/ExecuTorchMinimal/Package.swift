// swift-tools-version: 6.2
import PackageDescription

// Minimal release-only ExecuTorch SwiftPM wrapper.
// Keeps package name "executorch" so SwiftPM emits the exact
// "executorch_backend_mlx_resources.bundle" name expected by backend_mlx.
// Only downloads the 3 release XCFrameworks (~14 MB total) instead of the
// full upstream manifest's 24 debug+release artifacts (~2.9 GB).

let version = "1.8.0.20261218"
let baseURL = "https://ossci-ios.s3.amazonaws.com/executorch/"

let package = Package(
    name: "executorch",
    platforms: [
        .iOS(.v17),
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "executorch",
            targets: ["executorch_with_dependencies"]
        ),
        .library(
            name: "backend_mlx",
            targets: ["backend_mlx_with_dependencies", "MLXMemoryControl"]
        ),
        .library(
            name: "backend_coreml",
            targets: ["backend_coreml_with_dependencies"]
        )
    ],
    targets: [
        .binaryTarget(
            name: "executorch",
            url: "\(baseURL)executorch-\(version).zip",
            checksum: "50be32cd2205f8c2de17d61a7d1a523bac9a281fca1c0732f2a1a1258df152e0"
        ),
        .binaryTarget(
            name: "backend_mlx",
            url: "\(baseURL)backend_mlx-\(version).zip",
            checksum: "bbc0c8ceef7dc19a40cec89fb003180b9809b68d508723dba8b5ddf8e07a63ba"
        ),
        .binaryTarget(
            name: "backend_coreml",
            url: "\(baseURL)backend_coreml-\(version).zip",
            checksum: "448c6638ffeaa4b7f98309b2fb12a00f7aeb0b9b332da7b1c5f2a883fa04086f"
        ),
        .target(
            name: "backend_mlx_resources",
            path: "Sources/backend_mlx_resources",
            resources: [
                .copy("mlx-ios.metallib"),
                .copy("mlx-ios-simulator.metallib"),
                .copy("mlx-macos.metallib")
            ]
        ),
        .target(
            name: "executorch_with_dependencies",
            dependencies: ["executorch"],
            path: "Sources/executorch",
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreImage"),
                .linkedFramework("CoreVideo"),
                .linkedFramework("Foundation"),
                .linkedLibrary("c++")
            ]
        ),
        .target(
            name: "backend_mlx_with_dependencies",
            dependencies: ["backend_mlx", "backend_mlx_resources"],
            path: "Sources/backend_mlx",
            linkerSettings: [
                .linkedFramework("Metal"),
                .linkedFramework("Foundation"),
                .linkedFramework("QuartzCore")
            ]
        ),
        .target(
            name: "MLXMemoryControl",
            dependencies: ["backend_mlx"],
            path: "Sources/MLXMemoryControl",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedLibrary("c++")
            ]
        ),
        .target(
            name: "backend_coreml_with_dependencies",
            dependencies: ["backend_coreml"],
            path: "Sources/backend_coreml",
            linkerSettings: [
                .linkedFramework("Accelerate"),
                .linkedFramework("CoreML"),
                .linkedLibrary("sqlite3")
            ]
        )
    ]
)

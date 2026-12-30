// swift-tools-version: 5.10
import PackageDescription

// SwiftPM verifies the pinned release at build time. The app only downloads weights.
let package = Package(
    name: "NotchlyLlama",
    platforms: [.macOS(.v14)],
    products: [.library(name: "NotchlyLlama", targets: ["llama"])],
    targets: [
        .binaryTarget(
            name: "llama",
            url: "https://github.com/ggml-org/llama.cpp/releases/download/b13839/llama-b13839-xcframework.zip",
            checksum: "292c926aa870221fc733588f18fe3867bdb9f8f09ee7e8bfab3f78fbf78e668d"
        )
    ]
)

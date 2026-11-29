// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ManualAITranslation",
    platforms: [.iOS(.v15), .macOS(.v13)],
    products: [.library(name: "ManualAITranslation", targets: ["ManualAITranslation"])],
    targets: [
        .target(name: "ManualAITranslation"),
        .testTarget(name: "ManualAITranslationTests", dependencies: ["ManualAITranslation"])
    ]
)

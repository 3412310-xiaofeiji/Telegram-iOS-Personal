// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ManualAITranslation",
    platforms: [.iOS(.v15), .macOS(.v13)],
    products: [.library(name: "ManualAITranslation", targets: ["ManualAITranslation"])],
    dependencies: [.package(path: "../PersonalChatGPTTranslation")],
    targets: [
        .target(name: "ManualAITranslation", dependencies: [.product(name: "ChatGPTTranslation", package: "personalchatgpttranslation")], linkerSettings: [.linkedLibrary("z")]),
        .testTarget(name: "ManualAITranslationTests", dependencies: ["ManualAITranslation"])
    ]
)

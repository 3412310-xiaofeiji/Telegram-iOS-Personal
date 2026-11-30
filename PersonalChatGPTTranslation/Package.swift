// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "ChatGPTTranslation", platforms: [.iOS(.v15), .macOS(.v12)],
    products: [.library(name: "ChatGPTTranslation", targets: ["ChatGPTTranslation"])],
    targets: [.target(name: "ChatGPTTranslation"),
              .testTarget(name: "ChatGPTTranslationTests", dependencies: ["ChatGPTTranslation"])])

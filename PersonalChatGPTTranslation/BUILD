load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(
    name = "SystemFrameworks",
    sdk_frameworks = ["Foundation", "Security", "CryptoKit", "Network", "UIKit", "SwiftUI", "SafariServices", "UniformTypeIdentifiers"],
)

swift_library(
    name = "ChatGPTTranslation",
    module_name = "ChatGPTTranslation",
    srcs = glob(["Sources/ChatGPTTranslation/*.swift"]),
    deps = [":SystemFrameworks"],
    visibility = ["//visibility:public"],
)

load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(name = "SystemFrameworks", sdk_dylibs = ["z"], sdk_frameworks = ["Foundation", "Security", "CryptoKit", "UIKit", "SwiftUI", "UniformTypeIdentifiers"])


swift_library(
    name = "ManualAITranslation",
    module_name = "ManualAITranslation",
    srcs = glob(["Sources/ManualAITranslation/*.swift"]),
    deps = [":SystemFrameworks", "//PersonalChatGPTTranslation:ChatGPTTranslation"],
    visibility = ["//visibility:public"],
)

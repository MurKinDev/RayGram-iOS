load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Ray stage 07: read-only Telegram adapter and the twelve localRead tools. This module only depends
# on Telegram data/engine modules below TelegramUI; it never imports TelegramUI or RGRayAgent.
swift_library(
    name = "RGRayReads",
    module_name = "RGRayReads",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RayKit/RayContracts:RayContracts",
        "//Raygram/RGCore:RGCore",
        "//Raygram/Features/Shared:RGFeaturesShared",
        "//submodules/AccountContext:AccountContext",
        "//submodules/Postbox:Postbox",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host tests compile the Foundation-only support and tool sources directly with the tests. No
# Telegram, Postbox, UIKit or account is required.
swift_test(
    name = "RGRayReadsTests",
    srcs = glob([
        "Sources/RGRayReadSupport.swift",
        "Sources/RGRayReadTools.swift",
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RayKit/RayContracts:RayContracts",
    ],
)

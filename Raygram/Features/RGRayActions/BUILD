load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Ray stage 06/07: Telegram actions adapter and action tools. It only knows Telegram data/engine and
# chat state modules below TelegramUI; it never imports TelegramUI or RGRayAgent. The action tools
# compile without Telegram; only the actor links the native engine.
swift_library(
    name = "RGRayActions",
    module_name = "RGRayActions",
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
        "//submodules/ChatInterfaceState:ChatInterfaceState",
        "//submodules/Display:Display",
        "//submodules/Postbox:Postbox",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/TelegramCore:TelegramCore",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host tests compile the Foundation-only support and action tools together with the tests. No
# Telegram, Postbox, UIKit or account is required; the recording mock counts every call.
swift_test(
    name = "RGRayActionsTests",
    srcs = glob([
        "Sources/RGRayActionSupport.swift",
        "Sources/RGRayActionTools.swift",
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RayKit/RayContracts:RayContracts",
    ],
)

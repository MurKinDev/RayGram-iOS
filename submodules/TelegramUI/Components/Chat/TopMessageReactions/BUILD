load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "TopMessageReactions",
    module_name = "TopMessageReactions",
    srcs = glob([
        "Sources/**/*.swift",
    ]) + [
        # RAY: own recent reactions point (W2-5)
        "//Raygram/Features/Interface:TopMessageReactionsPointSources",
    ],
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/TelegramCore",
        "//submodules/AccountContext",
        "//submodules/ReactionSelectionNode",
        # RAY: hook points
        "//Raygram/RGCore:RGCore",
    ],
    visibility = [
        "//visibility:public",
    ],
)

load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Light shared part of the features, linked into the extensions. Sources/<Zone>/** belong to the
# zone owners; the aggregator Sources/RGFeaturesShared.swift and this BUILD belong to W1-2.
# May depend on RGCore, TelegramCore, Postbox, SwiftSignalKit and nothing else (FOUNDATION_SPEC §1.1).
swift_library(
    name = "RGFeaturesShared",
    module_name = "RGFeaturesShared",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RGCore:RGCore",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/Postbox:Postbox",
        "//submodules/TelegramCore:TelegramCore",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# The anti-delete model (index, export, quotes) without iOS dependencies, for the host test
# RGAntiDeleteTests in //Raygram/Features/AntiDelete (W2-2 request P5). Not part of the app build.
filegroup(
    name = "AntiDeleteModelSources",
    srcs = glob(["Sources/AntiDelete/Model/**/*.swift"]),
    visibility = ["//Raygram/Features/AntiDelete:__pkg__"],
)

# Host (macOS) tests of the pure merges of 2026-10-27 — the one send delay and the one «no pull to the
# next channel or topic» switch: only their Foundation files. Not part of the app build. Run with
#   ./build-input/bazel-9.2.0-darwin-arm64 test //Raygram/Features/Shared:RGFeaturesSharedTests
swift_test(
    name = "RGFeaturesSharedTests",
    srcs = [
        "Sources/RayMode/RGSendDelaySeconds.swift",
        "Sources/Messages/RGScrollToNextMerge.swift",
    ] + glob([
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
)

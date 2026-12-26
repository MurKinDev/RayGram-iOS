load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Prompt construction, layered context, token accounting, pruning and compaction for Ray.
# No Telegram, UI or network dependencies.
swift_library(
    name = "RayContext",
    module_name = "RayContext",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RayKit/RayContracts:RayContracts",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_test(
    name = "RayContextTests",
    srcs = glob([
        "Sources/**/*.swift",
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RayKit/RayContracts:RayContracts",
        "//Raygram/RayKit/RayTestSupport:RayTestSupport",
    ],
)

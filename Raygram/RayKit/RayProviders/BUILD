load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# OpenAI-compatible provider: URL/prefix handling, streaming SSE, non-streaming JSON, models and the
# deliberate connection check. No Telegram, no UI.
swift_library(
    name = "RayProviders",
    module_name = "RayProviders",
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
    name = "RayProvidersTests",
    srcs = glob([
        "Sources/**/*.swift",
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RayKit/RayContracts:RayContracts",
    ],
)

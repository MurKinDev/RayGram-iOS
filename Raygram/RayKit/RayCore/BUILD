load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# The local agent loop: tool registry, no-progress guard, context window, the four safe tools and
# the runner. No Telegram, no UI, no network.
swift_library(
    name = "RayCore",
    module_name = "RayCore",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RayKit/RayContracts:RayContracts",
        "//Raygram/RayKit/RayTools:RayTools",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host tests: the core sources are compiled into the test module, so no app or Telegram is needed.
swift_test(
    name = "RayCoreTests",
    srcs = glob([
        "Sources/**/*.swift",
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RayKit/RayContracts:RayContracts",
        "//Raygram/RayKit/RayTools:RayTools",
        "//Raygram/RayKit/RayTestSupport:RayTestSupport",
        "//Raygram/RayKit/RayContext:RayContext",
        "//Raygram/RayKit/RayMemory:RayMemory",
    ],
)

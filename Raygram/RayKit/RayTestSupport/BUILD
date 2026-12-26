load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# Deterministic fakes for host tests: scripted provider, memory store, clocks and id generators.
swift_library(
    name = "RayTestSupport",
    module_name = "RayTestSupport",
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

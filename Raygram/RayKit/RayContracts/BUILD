load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Contracts of the Ray runtime: identifiers, messages, events, provider/tool protocols, policy.
# No UIKit, no Telegram, no network: the core must build for the host and be testable without the app.
swift_library(
    name = "RayContracts",
    module_name = "RayContracts",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_test(
    name = "RayContractsTests",
    srcs = glob([
        "Sources/**/*.swift",
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
)

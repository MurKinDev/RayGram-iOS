load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Pure people resolution: ranking exact PeerId, owner-confirmed aliases, display names and
# usernames. No UIKit, Telegram, storage or network: the same code runs on the host and in tests.
swift_library(
    name = "RayPeople",
    module_name = "RayPeople",
    srcs = glob(["Sources/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    visibility = ["//visibility:public"],
    deps = ["//Raygram/RayKit/RayContracts:RayContracts"],
)

swift_test(
    name = "RayPeopleTests",
    srcs = glob(["Sources/**/*.swift", "Tests/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    deps = ["//Raygram/RayKit/RayContracts:RayContracts"],
)

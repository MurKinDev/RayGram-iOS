load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "RayAutonomy",
    module_name = "RayAutonomy",
    srcs = glob(["Sources/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    deps = ["//Raygram/RayKit/RayContracts:RayContracts"],
    visibility = ["//visibility:public"],
)

swift_test(
    name = "RayAutonomyTests",
    srcs = glob(["Sources/**/*.swift", "Tests/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    deps = ["//Raygram/RayKit/RayContracts:RayContracts"],
)

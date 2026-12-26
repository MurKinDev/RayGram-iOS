load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "RaySubagents",
    module_name = "RaySubagents",
    srcs = glob(["Sources/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    deps = ["//Raygram/RayKit/RayContracts:RayContracts"],
    visibility = ["//visibility:public"],
)

swift_test(
    name = "RaySubagentsTests",
    srcs = glob(["Sources/**/*.swift", "Tests/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    deps = ["//Raygram/RayKit/RayContracts:RayContracts"],
)

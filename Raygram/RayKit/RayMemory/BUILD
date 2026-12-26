load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

swift_library(
    name = "RayMemory",
    module_name = "RayMemory",
    srcs = glob(["Sources/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    visibility = ["//visibility:public"],
    deps = ["//Raygram/RayKit/RayContracts:RayContracts"],
)

swift_test(
    name = "RayMemoryTests",
    srcs = glob(["Sources/**/*.swift", "Tests/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    deps = ["//Raygram/RayKit/RayContracts:RayContracts"],
)

load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "ImageCompression",
    module_name = "ImageCompression",
    srcs = glob([
        "Sources/**/*.swift",
    ]) + [
        # RAY: outgoing photo size / quality / pixels (RGOutgoingImageHooks)
        "//Raygram/RGHooks:ImageCompressionHookSources",
    ],
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/MozjpegBinding:MozjpegBinding",
        # RAY: hook points
        "//Raygram/RGCore:RGCore",
    ],
    visibility = [
        "//visibility:public",
    ],
)

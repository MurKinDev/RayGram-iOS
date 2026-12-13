load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

filegroup(
    name = "RGPayWallAssets",
    srcs = glob(["Images.xcassets/**"]),
    visibility = ["//visibility:public"],
)

swift_library(
    name = "RGPayWall",
    module_name = "RGPayWall",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RGIAP:RGIAP",
        "//Raygram/RGLogging:RGLogging",
        "//Raygram/RGSimpleSettings:RGSimpleSettings",
        "//Raygram/RGSwiftUI:RGSwiftUI",
        "//Raygram/RGStrings:RGStrings",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//Raygram/RGConfig:RGConfig",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/LegacyUI:LegacyUI",
        "//submodules/Display:Display",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
    ],
    visibility = [
        "//visibility:public",
    ],
)

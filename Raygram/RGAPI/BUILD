load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "RGAPI",
    module_name = "RGAPI",
    srcs = glob([
		"Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//Raygram/RGLogging:RGLogging",
        "//Raygram/RGWebAppExtensions:RGWebAppExtensions",
        "//Raygram/RGSimpleSettings:RGSimpleSettings",
        "//Raygram/RGWebSettingsScheme:RGWebSettingsScheme",
        "//Raygram/RGRegDateScheme:RGRegDateScheme",
        "//Raygram/RGRequests:RGRequests",
        "//Raygram/RGConfig:RGConfig"
    ],
    visibility = [
        "//visibility:public",
    ],
)

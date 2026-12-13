load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "RGRegDate",
    module_name = "RGRegDate",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RGRegDateScheme:RGRegDateScheme",
        "//Raygram/RGSimpleSettings:RGSimpleSettings",
        "//Raygram/RGAPI:RGAPI",
        "//Raygram/RGAPIToken:RGAPIToken",
        "//Raygram/RGDeviceToken:RGDeviceToken",
        "//Raygram/RGStrings:RGStrings",

        "//submodules/AccountContext:AccountContext",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//Raygram/RGLogging:RGLogging",
    ],
    visibility = [
        "//visibility:public",
    ],
)
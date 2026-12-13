load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "RGAPIWebSettings",
    module_name = "RGAPIWebSettings",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RGAPI:RGAPI",
        "//Raygram/RGAPIToken:RGAPIToken",
        "//Raygram/RGLogging:RGLogging",
        "//Raygram/RGSimpleSettings:RGSimpleSettings",
        "//submodules/AccountContext:AccountContext",
        "//submodules/TelegramCore:TelegramCore",
    ],
    visibility = [
        "//visibility:public",
    ],
)

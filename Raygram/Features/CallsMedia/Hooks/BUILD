load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# Extension points of the «Calls» zone for the upstream call modules (TelegramCallsUI) that sit BELOW
# RGCallsMedia and do not see RGHooks. Owner: W3-3. The handlers live in RGCallsMedia (and, for the
# masks column of the call overlay, in W3-2's module); an empty point means upstream behaviour.
# Same pattern as //Raygram/Features/Appearance:RGAppearanceSettings (W2-4).
swift_library(
    name = "RGCallsMediaHooks",
    module_name = "RGCallsMediaHooks",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RGCore:RGCore",
        "//Raygram/Features/CallsMedia/CallAudio:RGCallAudio",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/Display:Display",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/TelegramVoip:TelegramVoip",
        "//submodules/AccountContext:AccountContext",
    ],
    visibility = [
        "//visibility:public",
    ],
)

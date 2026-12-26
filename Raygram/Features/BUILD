load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# Aggregator of the feature modules: only `register()` calls. TelegramUI depends on it.
# Owner: W1-2; the twelve feature modules are listed once here so nobody edits it in waves 2–4.
swift_library(
    name = "RGFeatures",
    module_name = "RGFeatures",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RGSettingsMenu:RGSettingsMenu",
        "//Raygram/Features/Shared:RGFeaturesShared",
        "//Raygram/Features/RayMode:RGRayMode",
        "//Raygram/Features/AntiDelete:RGAntiDelete",
        "//Raygram/Features/Messages:RGMessages",
        "//Raygram/Features/Appearance:RGAppearance",
        "//Raygram/Features/Interface:RGInterface",
        "//Raygram/Features/Voice:RGVoice",
        "//Raygram/Features/CameraMasks:RGCameraMasks",
        "//Raygram/Features/CallsMedia:RGCallsMedia",
        "//Raygram/Features/Security:RGSecurity",
        "//Raygram/Features/NetworkSpoof:RGNetworkSpoof",
        "//Raygram/Features/Vless:RGVless",
        "//Raygram/Features/ProfileExport:RGProfileExport",
        # W5-SG: Swiftgram-parity features
        "//Raygram/Features/Extras:RGExtras",
        "//Raygram/Features/TikTok:RGTikTok",
        "//Raygram/Features/LocalPremium:RGLocalPremium",
        "//Raygram/Features/Plugins:RGPlugins",
        "//Raygram/Features/RGRayAgent:RGRayAgent",
    ],
    visibility = [
        "//visibility:public",
    ],
)

load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Ray: the settings screen, the dialog and the registration of the feature. The engine itself lives
# in the RayKit targets; this module is the only place that knows Telegram, the theme and the menu.
swift_library(
    name = "RGRayAgent",
    module_name = "RGRayAgent",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RayKit/RayContracts:RayContracts",
        "//Raygram/RayKit/RayCore:RayCore",
        "//Raygram/RayKit/RayProviders:RayProviders",
        "//Raygram/RayKit/RayStorage:RayStorage",
        "//Raygram/RayKit/RayContext:RayContext",
        "//Raygram/RayKit/RayMemory:RayMemory",
        "//Raygram/RayKit/RaySkills:RaySkills",
        "//Raygram/RayKit/RaySubagents:RaySubagents",
        "//Raygram/RayKit/RayAutonomy:RayAutonomy",
        "//Raygram/RayKit/RayWeb:RayWeb",
        "//Raygram/Features/Voice:RGVoiceTranscription",
        "//submodules/MediaPlayer:UniversalMediaPlayer",
        "//Raygram/RayKit/RayPeople:RayPeople",
        "//Raygram/Features/RGRayReads:RGRayReads",
        "//Raygram/Features/RGRayActions:RGRayActions",
        "//Raygram/RGCore:RGCore",
        "//Raygram/RGHooks:RGHooks",
        "//Raygram/RGSettingsMenu:RGSettingsMenu",
        "//Raygram/Features/Shared:RGFeaturesShared",
        "//submodules/AccountContext:AccountContext",
        "//submodules/AppBundle:AppBundle",
        "//submodules/ContextUI:ContextUI",
        "//submodules/Display:Display",
        "//submodules/Postbox:Postbox",
        "//submodules/PromptUI:PromptUI",
        "//submodules/UndoUI:UndoUI",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/ComponentFlow:ComponentFlow",
        "//submodules/ChatListUI:ChatListUI",
        "//submodules/TelegramUI/Components/GlassBackgroundComponent:GlassBackgroundComponent",
        "//submodules/TelegramUI/Components/NavigationBarComponent",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host (macOS) tests of the pure state model and access-policy transformation (no UIKit, no
# Telegram, no network):
#   ./build-input/bazel-9.2.0-darwin-arm64 test //Raygram/Features/RGRayAgent:RGRayTurnStateTests
swift_test(
    name = "RGRayTurnStateTests",
    srcs = glob([
        "Sources/State/**/*.swift",
        "Sources/RGRaySkillTool.swift",
        "Sources/RGRayPluginRewrite.swift",
        "Tests/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RayKit/RayContracts:RayContracts",
        "//Raygram/RayKit/RayPeople:RayPeople",
        "//Raygram/RayKit/RaySkills:RaySkills",
    ],
)

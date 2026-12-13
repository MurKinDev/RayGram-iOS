load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# Feature module RGExtras (W5-SG): the Swiftgram user features RayGram did not have yet, written as
# RayGram features. Settings and the policy read by upstream call sites live in RGFeaturesShared
# (Sources/Extras). May depend on everything below TelegramUI; never on TelegramUI or another
# RG<Feature> module (FOUNDATION_SPEC §1.1).
swift_library(
    name = "RGExtras",
    module_name = "RGExtras",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":RGExtrasHooks",
        "//Raygram/RGCore:RGCore",
        "//Raygram/RGHooks:RGHooks",
        "//Raygram/RGSettingsMenu:RGSettingsMenu",
        "//Raygram/Features/Shared:RGFeaturesShared",
        # Legacy profile and gallery readers, strings, session backup and web settings.
        "//Raygram/RGSimpleSettings:RGSimpleSettings",
        "//Raygram/RGStrings:RGStrings",
        "//Raygram/RGProUI:RGProUI",
        "//Raygram/RGAPIToken:RGAPIToken",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/Postbox:Postbox",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/AccountContext:AccountContext",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/Display:Display",
        "//submodules/ContextUI:ContextUI",
        "//submodules/AppBundle:AppBundle",
        "//submodules/UndoUI:UndoUI",
        "//submodules/PeerInfoUI:PeerInfoUI",
        "//submodules/ChatInterfaceState:ChatInterfaceState",
        # «Переслать без автора»: the picker's comment and «Запланировать» (as in Telegram's forward).
        "//submodules/TextFormat:TextFormat",
        "//submodules/TelegramUI/Components/ChatScheduleTimeController:ChatScheduleTimeController",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# UI points with AccountContext (selection panel buttons, link menu, in-app browser). Below every
# module that calls them: ChatMessageSelectionInputPanelNode, TelegramUI.
swift_library(
    name = "RGExtrasHooks",
    module_name = "RGExtrasHooks",
    srcs = glob([
        "Hooks/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RGCore:RGCore",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/AccountContext:AccountContext",
        "//submodules/Display:Display",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Points TelegramCore itself calls (in-chat search fallback, restriction text): compiled INTO
# TelegramCore, like //Raygram/RGHooks:TelegramCoreHookSources.
filegroup(
    name = "TelegramCoreSources",
    srcs = glob(["Core/**/*.swift"]),
    visibility = ["//visibility:public"],
)

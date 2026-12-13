load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# Feature module RGTikTok: a TikTok post downloaded by its link, without the watermark (OWN1108-C).
# May depend on everything below TelegramUI; never on TelegramUI or another GG<Feature> module
# (FOUNDATION_SPEC §1.1). RGExtrasHooks is a points library (the link menu), not the RGExtras module.
swift_library(
    name = "RGTikTok",
    module_name = "RGTikTok",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RGCore:RGCore",
        "//Raygram/RGHooks:RGHooks",
        "//Raygram/RGSettingsMenu:RGSettingsMenu",
        # «Скачать без водяного знака» in a link's long-press menu (RGExtrasUIHooks.linkActions).
        "//Raygram/Features/Extras:RGExtrasHooks",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/Display:Display",
        "//submodules/Postbox:Postbox",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/AccountContext:AccountContext",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        # The strip goes under the chat's header panels (pinned message), found by their view type.
        "//submodules/TelegramUI/Components/HeaderPanelContainerComponent:HeaderPanelContainerComponent",
        # The status panel in Telegram's look: a glass capsule and Telegram's round download status (2026-11-09).
        "//submodules/ComponentFlow:ComponentFlow",
        "//submodules/TelegramUI/Components/GlassBackgroundComponent:GlassBackgroundComponent",
        "//submodules/RadialStatusNode:RadialStatusNode",
    ],
    visibility = [
        "//visibility:public",
    ],
)

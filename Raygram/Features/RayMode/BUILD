load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# Feature module RGRayMode. Owner: W2-1 (from wave 2 on this BUILD belongs to the owner).
# May depend on everything below TelegramUI; never on TelegramUI or another RG<Feature> module
# (FOUNDATION_SPEC §1.1).
swift_library(
    name = "RGRayMode",
    module_name = "RGRayMode",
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
        "//Raygram/Features/Shared:RGFeaturesShared",
        # RGRayLegacyBridges mirror the rows into the host's legacy SGSimpleSettings keys.
        "//Raygram/RGSimpleSettings:RGSimpleSettings",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/Postbox:Postbox",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/AccountContext:AccountContext",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/Display:Display",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        # Explicit read receipts and "offline" (HOOKS.md: «Прочитать на сервере» is the zone's own request).
        "//submodules/TelegramApi:TelegramApi",
        "//submodules/MtProtoKit:MtProtoKit",
        # Exception screens, menu items, toasts and alerts.
        "//submodules/ItemListUI:ItemListUI",
        "//submodules/ItemListPeerItem:ItemListPeerItem",
        "//submodules/PresentationDataUtils:PresentationDataUtils",
        "//submodules/AlertUI:AlertUI",
        "//submodules/ContextUI:ContextUI",
        "//submodules/AppBundle:AppBundle",
        "//submodules/UndoUI:UndoUI",
        "//submodules/TooltipUI:TooltipUI",
        "//submodules/LocalizedPeerData:LocalizedPeerData",
        "//submodules/TelegramStringFormatting:TelegramStringFormatting",
        # RGChatListHooks (preview text of chats whose last message is hidden) compile into ChatListUI.
        "//submodules/ChatListUI:ChatListUI",
    ],
    visibility = [
        "//visibility:public",
    ],
)

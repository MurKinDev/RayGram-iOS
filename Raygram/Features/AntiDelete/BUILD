load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

# Feature module RGAntiDelete. Owner: W2-2 (from wave 2 on this BUILD belongs to the owner).
# May depend on everything below TelegramUI; never on TelegramUI or another RG<Feature> module
# (FOUNDATION_SPEC §1.1). The capture, the attributes and the index are in RGFeaturesShared
# (Sources/AntiDelete): the notification service links them too.
swift_library(
    name = "RGAntiDelete",
    module_name = "RGAntiDelete",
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
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/Postbox:Postbox",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/AccountContext:AccountContext",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/Display:Display",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/AppBundle:AppBundle",
        "//submodules/ContextUI:ContextUI",
        "//submodules/PromptUI:PromptUI",
        "//submodules/Pasteboard:Pasteboard",
        "//submodules/ItemListUI:ItemListUI",
        "//submodules/ItemListPeerItem:ItemListPeerItem",
        "//submodules/PresentationDataUtils:PresentationDataUtils",
        "//submodules/LocalizedPeerData:LocalizedPeerData",
        "//submodules/TelegramStringFormatting:TelegramStringFormatting",
        # RGChatListHooks (chat list preview) and chatListFilterPredicate (folder exclusions).
        "//submodules/ChatListUI:ChatListUI",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# The bookmark row under the chat search field. A separate small library because the upstream
# component ChatSearchNavigationContentNode (W2-2's file, HOOKS.md §3) links it: it may only
# depend on modules below that component, never on RGAntiDelete itself.
swift_library(
    name = "RGBookmarkSearchRow",
    module_name = "RGBookmarkSearchRow",
    srcs = glob([
        "SearchRow/Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RGCore:RGCore",
        "//Raygram/Features/Shared:RGFeaturesShared",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/Postbox:Postbox",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/AccountContext:AccountContext",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/Display:Display",
    ],
    visibility = [
        "//visibility:public",
    ],
)

# Host (macOS) tests of the pure model of anti-delete: the index (logs, caps, pruning, pages,
# summaries), the inbox records of the notification service, the migration of the old RayGram
# archive and the reply quote. Only those sources and RGCore are compiled, like RGCoreTests.
#   ./build-input/bazel-9.2.0-darwin-arm64 test //Raygram/Features/AntiDelete:RGAntiDeleteTests
# The model sources live in RGFeaturesShared (Sources/AntiDelete/Model); the filegroup that exports
# them is requested from the orchestrator (requests/W2-2.md, P5).
swift_test(
    name = "RGAntiDeleteTests",
    srcs = glob([
        "Tests/**/*.swift",
    ]) + [
        "//Raygram/Features/Shared:AntiDeleteModelSources",
    ],
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RGCore:RGCore",
    ],
)

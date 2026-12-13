load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")


swift_library(
    name = "RGProUI",
    module_name = "RGProUI",
    srcs = glob([
		"Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RGKeychainBackupManager:RGKeychainBackupManager",
        "//Raygram/RGItemListUI:RGItemListUI",
        "//Raygram/RGLogging:RGLogging",
        "//Raygram/RGSimpleSettings:RGSimpleSettings",
        "//Raygram/RGCore:RGCore",
        "//Raygram/Features/Shared:RGFeaturesShared",
        "//Raygram/RGStrings:RGStrings",
        "//Raygram/RGAPI:RGAPI",
        "//Raygram/RGAPIToken:RGAPIToken",
        "//Raygram/RGSwiftUI:RGSwiftUI",
        #
        "//submodules/SettingsUI:SettingsUI",
        #
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/Display:Display",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/MtProtoKit:MtProtoKit",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
        "//submodules/ItemListUI:ItemListUI",
        "//submodules/PresentationDataUtils:PresentationDataUtils",
        "//submodules/OverlayStatusController:OverlayStatusController",
        "//submodules/AccountContext:AccountContext",
        "//submodules/AppBundle:AppBundle",
        "//submodules/TelegramUI/Components/Settings/PeerNameColorScreen",
        "//submodules/UndoUI:UndoUI",
        "//submodules/LegacyUI:LegacyUI",
    ],
    visibility = [
        "//visibility:public",
    ],
)

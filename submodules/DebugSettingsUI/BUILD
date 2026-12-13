load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

# Shared by authorization, the debug menu, and RayGram settings.
swift_library(
    name = "LoginDiagnosticsUI",
    module_name = "LoginDiagnosticsUI",
    srcs = ["LoginDiagnosticsUI/LoginDiagnosticsPresentation.swift"],
    copts = ["-warnings-as-errors"],
    deps = [
        "//Raygram/RGCore:RGCore",
        "//submodules/Display:Display",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
    ],
    visibility = [
        "//Raygram/RGSettingsMenu:__pkg__",
        "//submodules/AuthorizationUI:__pkg__",
    ],
)

# MARK: Swiftgram
sgdeps = [
    "//Raygram/RGDebugUI:RGDebugUI",
    "//Raygram/RGLogging:RGLogging",
    "//Raygram/RGLoggingComposer:RGLoggingComposer",
    "//Raygram/RGSimpleSettings:RGSimpleSettings"
]
#

swift_library(
    name = "DebugSettingsUI",
    module_name = "DebugSettingsUI",
    srcs = glob([
		"Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = sgdeps + [ # MARK: Swiftgram
        "//submodules/BuildConfig:BuildConfig",
        ":LoginDiagnosticsUI",
        "//submodules/CrashReporting:CrashReporting",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/Display:Display",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/MtProtoKit:MtProtoKit",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
        "//submodules/ItemListUI:ItemListUI",
        "//submodules/PresentationDataUtils:PresentationDataUtils",
        "//submodules/OverlayStatusController:OverlayStatusController",
        "//submodules/UndoUI:UndoUI",
        "//submodules/ContextUI:ContextUI",
        "//submodules/AccountContext:AccountContext",
        "//submodules/TelegramUI/Components/MessageWidget/MessageWidget",
        "//submodules/TelegramUI/Components/MessageWidget/MessageWidgetStress",
        # Debug Settings ▸ "Widget extension self-test".
        "//submodules/TelegramUI/Components/MessageWidget/WidgetExtensionProtocol",
        "//submodules/TelegramUI/Components/MessageWidget/WidgetRuntimeExtension:WidgetRuntimeExtensionLib",
        "//submodules/AppBundle:AppBundle",
        "//submodules/GZip:GZip",
        "//third-party/ZipArchive:ZipArchive",
        "//submodules/InAppPurchaseManager:InAppPurchaseManager",
        "//submodules/TelegramVoip",
        "//submodules/ComponentFlow",
        "//submodules/TelegramUI/Components/AlertComponent",
        "//submodules/TelegramUI/Components/AlertComponent/AlertCheckComponent",
        "//submodules/TelegramUI/Components/AlertComponent/AlertInputFieldComponent",
        "//submodules/WalletContext",
        "//submodules/CpuProfiler:CpuProfiler",
        "//submodules/TelegramUI/Components/MediaEditor/ImageObjectSeparation",
        "//submodules/TelegramUI/Components/MediaEditor/ImageInpainting",
        "//submodules/TelegramUI/Components/FaceScanScreen",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictation",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine",
        "//submodules/TelegramUI/Components/Chat/ChatMessageLocalTranscription",
    ],
    visibility = [
        "//visibility:public",
    ],
)

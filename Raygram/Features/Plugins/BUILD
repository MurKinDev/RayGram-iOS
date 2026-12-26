load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library", "swift_test")

filegroup(
    name = "RGPythonResources",
    srcs = [
        "Docs/RGPythonAPI.md",
        "Python/RGPythonBridge.js",
        "Python/RGPythonEnvironment.js",
        "Python/RGPythonPreflight.js",
        "Python/RGPythonSDK.py",
        "Python/Compat/android_utils.py",
        "Python/Compat/base64.py",
        "Python/Compat/base_plugin.py",
        "Python/Compat/client_utils.py",
        "Python/Compat/extera_classes.py",
        "Python/Compat/extera_text_formatting.py",
        "Python/Compat/file_utils.py",
        "Python/Compat/hook_utils.py",
        "Python/Compat/log_utils.py",
        "Python/Compat/markdown_utils.py",
        "Python/Compat/re.py",
        "Python/Compat/datetime.py",
        "Python/Compat/collections.py",
        "Python/Compat/typing.py",
        "Python/Compat/ui_alert.py",
        "Python/Compat/ui_bulletin.py",
        "Python/Compat/urllib_parse.py",
        "Python/Compat/uuid.py",
        "Python/Vendor/RGBrython.min.js",
        "Python/Vendor/RGBrythonLicense.txt",
        "Python/Vendor/RGBrythonModules.js",
    ],
    visibility = ["//Telegram:__pkg__"],
)

swift_library(
    name = "RGPlugins",
    module_name = "RGPlugins",
    srcs = glob(["Sources/**/*.swift"]),
    copts = ["-warnings-as-errors"],
    deps = [
        "//Raygram/RGCore:RGCore",
        "//Raygram/RGHooks:RGHooks",
        "//Raygram/RGSettingsMenu:RGSettingsMenu",
        "//submodules/AccountContext:AccountContext",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/ContextUI:ContextUI",
        "//submodules/Display:Display",
        "//submodules/ItemListUI:ItemListUI",
        "//submodules/Postbox:Postbox",
        "//submodules/PresentationDataUtils:PresentationDataUtils",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/TextFormat:TextFormat",
        "//submodules/UndoUI:UndoUI",
    ],
    visibility = ["//visibility:public"],
)

# Compile only the platform-independent plugin core and JavaScriptCore runtime on macOS.
swift_test(
    name = "RGPluginsTests",
    data = [":RGPythonResources"],
    srcs = glob([
        "Sources/Core/**/*.swift",
        "Tests/**/*.swift",
    ]),
    copts = ["-warnings-as-errors"],
)

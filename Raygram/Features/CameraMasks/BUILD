load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@rules_cc//cc:objc_library.bzl", "objc_library")

# Owner: W3-2. Targets:
#
#   RGCameraPipeline  — what the upstream camera modules read: round video / watermark / gallery
#                       camera settings, the recording snapshot, the frame processor protocol and
#                       the camera hook points, the watermark renderer, audio post-processing of
#                       round videos. RGCore + SwiftSignalKit only, so Camera, CameraNeo,
#                       CameraLegacy, MediaEditor, MediaPickerUI and VideoMessageCameraScreen can
#                       depend on it (like RGAppearanceSettings of W2-4).
#   RGCallFrameBridge — Objective-C, Foundation + CoreVideo only: the one hook tgcalls'
#                       VideoCameraCapturer calls for every call frame (masks in calls).
#   RGCallCameraHooks — RGCore + TelegramVoip: the call camera points TelegramCallsUI asks
#                       (a capturer fed by the virtual camera instead of the device camera).
#   RGCameraMasks     — the feature: mask engine (Core Image + Vision), catalog, own masks, studio,
#                       menus, the round-video camera extension, calls (masks, virtual camera),
#                       «video → round video», photo watermark, migration.
#
# Filegroup compiled INTO VideoMessageCameraScreen (its BUILD lists the label in srcs), so the code
# stays under RayGram/: the video part of the round video settings on the camera screen.

swift_library(
    name = "RGCameraPipeline",
    module_name = "RGCameraPipeline",
    srcs = glob([
        "Pipeline/Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RGCore:RGCore",
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
    ],
    visibility = [
        "//visibility:public",
    ],
)

objc_library(
    name = "RGCallFrameBridge",
    enable_modules = True,
    module_name = "RGCallFrameBridge",
    srcs = glob([
        "CallBridge/Sources/**/*.m",
    ]),
    copts = [
        "-Werror",
    ],
    hdrs = glob([
        "CallBridge/PublicHeaders/**/*.h",
    ]),
    includes = [
        "CallBridge/PublicHeaders",
    ],
    sdk_frameworks = [
        "Foundation",
        "CoreVideo",
    ],
    visibility = [
        "//visibility:public",
    ],
)

filegroup(
    name = "VideoMessageCameraScreenSources",
    srcs = glob([
        "Upstream/VideoMessageCameraScreen/**/*.swift",
    ]),
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "RGCallCameraHooks",
    module_name = "RGCallCameraHooks",
    srcs = glob([
        "CallHooks/Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Raygram/RGCore:RGCore",
        "//submodules/TelegramVoip:TelegramVoip",
    ],
    visibility = [
        "//visibility:public",
    ],
)

swift_library(
    name = "RGCameraMasks",
    module_name = "RGCameraMasks",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":RGCameraPipeline",
        ":RGCallFrameBridge",
        "//Raygram/RGCore:RGCore",
        "//Raygram/RGSimpleSettings:RGSimpleSettings",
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
        "//submodules/ItemListUI:ItemListUI",
        "//submodules/PresentationDataUtils:PresentationDataUtils",
        "//submodules/AppBundle:AppBundle",
        "//submodules/ImageCompression:ImageCompression",
        "//submodules/LocalMediaResources:LocalMediaResources",
        "//submodules/TelegramUI/Components/MediaEditor",
        "//submodules/LegacyComponents:LegacyComponents",
        "//submodules/PromptUI:PromptUI",
        ":RGCallCameraHooks",
        "//Raygram/Features/CallsMedia/Hooks:RGCallsMediaHooks",
        "//submodules/TelegramVoip:TelegramVoip",
    ],
    visibility = [
        "//visibility:public",
    ],
)

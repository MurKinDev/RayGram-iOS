load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

sgdeps = [
    "//Raygram/RGSimpleSettings:RGSimpleSettings"
]


swift_library(
    name = "ChatMessageInteractiveFileNode",
    module_name = "ChatMessageInteractiveFileNode",
    srcs = glob([
        "Sources/**/*.swift",
    ]) + [
        # RAY: word bubbles and the transcription quote (W3-1)
        "//Raygram/Features/Voice:ChatMessageInteractiveFileNodeSources",
    ],
    copts = [
        "-warnings-as-errors",
    ],
    deps = sgdeps + [
        "//submodules/AsyncDisplayKit",
        "//submodules/SSignalKit/SwiftSignalKit",
        "//submodules/Display",
        "//submodules/TelegramCore",
        "//submodules/MediaPlayer:UniversalMediaPlayer",
        "//submodules/TelegramPresentationData",
        "//submodules/AccountContext",
        "//submodules/PhotoResources",
        "//submodules/TelegramStringFormatting",
        "//submodules/SemanticStatusNode",
        "//submodules/FileMediaResourceStatus",
        "//submodules/CheckNode",
        "//submodules/MusicAlbumArtResources",
        "//submodules/AudioBlob",
        "//submodules/ContextUI",
        "//submodules/ChatPresentationInterfaceState",
        "//submodules/ComponentFlow",
        "//submodules/TelegramUI/Components/AudioTranscriptionButtonComponent",
        "//submodules/TelegramUI/Components/AudioWaveformComponent",
        "//submodules/ShimmerEffect",
        "//submodules/Media/ConvertOpusToAAC",
        "//submodules/Media/LocalAudioTranscription",
        "//submodules/TelegramUI/Components/Chat/ChatMessageLocalTranscription",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictation",
        "//submodules/TelegramUI/Components/Chat/ChatInputDictationEngine",
        "//submodules/TextSelectionNode",
        "//submodules/TelegramUI/Components/AudioTranscriptionPendingIndicatorComponent",
        "//submodules/UndoUI",
        "//submodules/TelegramNotices",
        "//submodules/TelegramUI/Components/ChatControllerInteraction",
        "//submodules/TelegramUI/Components/Chat/ChatMessageDateAndStatusNode",
        "//submodules/TelegramUI/Components/Chat/ChatHistoryEntry",
        "//submodules/TelegramUI/Components/Chat/ChatMessageItemCommon",
        "//submodules/TelegramUI/Components/Chat/ShimmeringLinkNode",
        "//submodules/AnimatedCountLabelNode",
        "//submodules/AudioWaveform",
        "//submodules/DeviceProximity",
        "//submodules/TelegramUI/Components/StaticGlassBackground",
        # RAY: transcription for everyone, word timings, quote (W3-1)
        "//Raygram/RGCore:RGCore",
        "//Raygram/Features/Voice:RGVoiceTranscription",
        "//submodules/TextFormat:TextFormat",
        "//submodules/LocalizedPeerData:LocalizedPeerData",
    ],
    visibility = [
        "//visibility:public",
    ],
)

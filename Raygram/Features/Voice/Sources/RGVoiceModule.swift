import Foundation
import AccountContext
import TelegramAudio
import RGCore
import RGHooks
import RGFeaturesShared

/// Entry point of the RGVoice feature module. Owner: W3-1.
public enum RGVoiceModule {
    /// Declares settings, menu rows, hook handlers and migrations. Called once on the main
    /// thread from `RGFeatures.registerAll()`, before `RGHookRegistry.freeze()`.
    public static func register() {
        // Settings are declared by RGVoiceShared (RGFeaturesShared): upstream modules read them.
        RGVoiceMigrations.register()
        RGVoiceMenu.register()

        // The voice changer: recorder (voice messages), round video audio stage, calls.
        RGVoiceMorphHooks.register()
        // «Всегда встроенный микрофон» (SG-F3), read by ManagedAudioSession while recording.
        RGAudioSessionHooks.prefersBuiltInMicrophoneForRecording.register({
            return RGVoiceSettings.builtInMicrophone.value
        }, order: 100)
        // Auto-transcription of own voice messages and round videos.
        RGAutoTranscription.register()

        RGLifecycleHooks.rootControllersDidLoad.register({ context, _ in
            let sharedContext = context.sharedContext
            RGVoiceAccounts.shared.start(sharedContext: sharedContext)
            RGVoiceCallEffectController.shared.start(sharedContext: sharedContext)
            RGVoiceKeepMusic.shared.start(sharedContext: sharedContext)
        }, order: 300)

        // Publishes the playback equalizer's parameters (one subscription for the process).
        RGVoiceEqualizer.start()
    }
}

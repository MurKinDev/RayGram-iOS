import Foundation
import RGCore

/// The part of RGVoice that the extensions (notification service, share) also link: settings with
/// `.extensions`, NSE handlers, attribute declarations. Owner: W3-1.
///
/// The voice settings are declared here rather than in RGVoice because upstream modules below the
/// feature layer read them on their hot paths (TelegramUI: the recorder and the playlist; the bubble
/// nodes: word bubbles). Reading is a snapshot load (RGCore), nothing else.
public enum RGVoiceShared {
    /// Called from `RGFeaturesShared.registerForApp()` and `.registerForExtension()`; check
    /// `RGCore.environment?.process` for what only one of them needs.
    public static func register() {
        RGVoiceSettings.declare()
        RGVoiceMessageAttributes.register()
    }
}

/// Every setting of the «Голос» zone, declared once. User switches are off by default; the «where to
/// apply» switches only act under their master switch, so the master alone gives a working default.
public enum RGVoiceSettings {
    // MARK: Voice changer

    public static let morphEnabled = RGSetting<Bool>("voice.morph.enabled", default: false)
    /// Preset id: anonymous, female, male, child, robot, custom (`RGVoicePresetID`).
    public static let morphPreset = RGSetting<String>("voice.morph.preset", default: "anonymous")
    public static let morphVoiceMessages = RGSetting<Bool>("voice.morph.voiceMessages", default: true)
    public static let morphRoundVideos = RGSetting<Bool>("voice.morph.roundVideos", default: true)
    public static let morphCalls = RGSetting<Bool>("voice.morph.calls", default: false)

    // MARK: «Свой голос» (user units, see RGVoiceParams)

    public static let customName = RGSetting<String>("voice.custom.name", default: "")
    /// Semitones −12…12.
    public static let customPitch = RGSetting<Double>("voice.custom.pitch", default: 0.0)
    /// −100…100 %.
    public static let customTimbre = RGSetting<Double>("voice.custom.timbre", default: 0.0)
    /// dB −12…12.
    public static let customBass = RGSetting<Double>("voice.custom.bass", default: 0.0)
    public static let customMid = RGSetting<Double>("voice.custom.mid", default: 0.0)
    public static let customTreble = RGSetting<Double>("voice.custom.treble", default: 0.0)
    public static let customGain = RGSetting<Double>("voice.custom.gain", default: 0.0)
    /// 0…100 %.
    public static let customDistortion = RGSetting<Double>("voice.custom.distortion", default: 0.0)
    public static let customReverb = RGSetting<Double>("voice.custom.reverb", default: 0.0)
    public static let customEcho = RGSetting<Double>("voice.custom.echo", default: 0.0)
    public static let customCompression = RGSetting<Double>("voice.custom.compression", default: 0.0)
    public static let customBreathiness = RGSetting<Double>("voice.custom.breathiness", default: 0.0)
    public static let customChorus = RGSetting<Double>("voice.custom.chorus", default: 0.0)
    public static let customFlanger = RGSetting<Double>("voice.custom.flanger", default: 0.0)
    public static let customVibratoDepth = RGSetting<Double>("voice.custom.vibratoDepth", default: 0.0)
    public static let customWet = RGSetting<Double>("voice.custom.wet", default: 100.0)
    /// Hz 0…12.
    public static let customVibratoRate = RGSetting<Double>("voice.custom.vibratoRate", default: 5.0)
    /// Hz 0…1000, 0 = off.
    public static let customRingMod = RGSetting<Double>("voice.custom.ringMod", default: 0.0)
    /// Bits 2…16, 16 = off.
    public static let customBitcrush = RGSetting<Double>("voice.custom.bitcrush", default: 16.0)
    public static let customTelephone = RGSetting<Bool>("voice.custom.telephone", default: false)

    // MARK: Playback equalizer

    public static let eqEnabled = RGSetting<Bool>("voice.eq.enabled", default: false)
    /// flat, bass, vocal, treble, custom.
    public static let eqPreset = RGSetting<String>("voice.eq.preset", default: "flat")
    /// dB −12…12; 60 Hz, 230 Hz, 910 Hz, 3.6 kHz, 14 kHz.
    public static let eqBand0 = RGSetting<Double>("voice.eq.band0", default: 0.0)
    public static let eqBand1 = RGSetting<Double>("voice.eq.band1", default: 0.0)
    public static let eqBand2 = RGSetting<Double>("voice.eq.band2", default: 0.0)
    public static let eqBand3 = RGSetting<Double>("voice.eq.band3", default: 0.0)
    public static let eqBand4 = RGSetting<Double>("voice.eq.band4", default: 0.0)
    public static let eqAudio = RGSetting<Bool>("voice.eq.audio", default: true)
    public static let eqRoundVideos = RGSetting<Bool>("voice.eq.roundVideos", default: true)
    public static let eqVideos = RGSetting<Bool>("voice.eq.videos", default: true)

    public static var eqBands: [RGSetting<Double>] {
        return [RGVoiceSettings.eqBand0, RGVoiceSettings.eqBand1, RGVoiceSettings.eqBand2, RGVoiceSettings.eqBand3, RGVoiceSettings.eqBand4]
    }

    // MARK: Transcription (the engine has no setting: owner's decision 2026-10-21)

    public static let wordBubbles = RGSetting<Bool>("voice.wordBubbles", default: false)
    public static let autoTranscribe = RGSetting<Bool>("voice.autoTranscribe.enabled", default: false)
    public static let autoTranscribeRoundVideos = RGSetting<Bool>("voice.autoTranscribe.roundVideos", default: false)
    /// plain, quote, bold, italic, underline, strikethrough, monospace, spoiler.
    public static let autoTranscribeFormat = RGSetting<String>("voice.autoTranscribe.format", default: "quote")
    public static let autoTranscribeTranslate = RGSetting<Bool>("voice.autoTranscribe.translate", default: false)
    /// Language code of the translation; "" = the language of Telegram's interface.
    public static let autoTranscribeLanguage = RGSetting<String>("voice.autoTranscribe.language", default: "")

    // MARK: Playback and recording

    /// Do not play the next unheard voice message / round video after the current one ends.
    public static let disableAutoplay = RGSetting<Bool>("voice.disableAutoplay", default: false)
    /// Record voice messages and round videos with the built-in microphone even with a headset (SG-F3).
    public static let builtInMicrophone = RGSetting<Bool>("voice.builtInMicrophone", default: false)
    /// Mirror of the upstream `MediaInputSettings.pauseMusicOnRecording` (inverted) so the menu row
    /// redraws when Data & Storage changes it. Upstream stays the only source of truth.
    public static let keepMusicMirror = RGSetting<Bool>("voice.keepMusicMirror", default: false, flags: [.noExport])

    static func declare() {
        let _ = RGVoiceSettings.morphEnabled
        let _ = RGVoiceSettings.morphPreset
        let _ = RGVoiceSettings.morphVoiceMessages
        let _ = RGVoiceSettings.morphRoundVideos
        let _ = RGVoiceSettings.morphCalls
        let _ = RGVoiceSettings.customName
        let _ = RGVoiceSettings.customPitch
        let _ = RGVoiceSettings.customTimbre
        let _ = RGVoiceSettings.customBass
        let _ = RGVoiceSettings.customMid
        let _ = RGVoiceSettings.customTreble
        let _ = RGVoiceSettings.customGain
        let _ = RGVoiceSettings.customDistortion
        let _ = RGVoiceSettings.customReverb
        let _ = RGVoiceSettings.customEcho
        let _ = RGVoiceSettings.customCompression
        let _ = RGVoiceSettings.customBreathiness
        let _ = RGVoiceSettings.customChorus
        let _ = RGVoiceSettings.customFlanger
        let _ = RGVoiceSettings.customVibratoDepth
        let _ = RGVoiceSettings.customWet
        let _ = RGVoiceSettings.customVibratoRate
        let _ = RGVoiceSettings.customRingMod
        let _ = RGVoiceSettings.customBitcrush
        let _ = RGVoiceSettings.customTelephone
        let _ = RGVoiceSettings.eqEnabled
        let _ = RGVoiceSettings.eqPreset
        let _ = RGVoiceSettings.eqBand0
        let _ = RGVoiceSettings.eqBand1
        let _ = RGVoiceSettings.eqBand2
        let _ = RGVoiceSettings.eqBand3
        let _ = RGVoiceSettings.eqBand4
        let _ = RGVoiceSettings.eqAudio
        let _ = RGVoiceSettings.eqRoundVideos
        let _ = RGVoiceSettings.eqVideos
        let _ = RGVoiceSettings.wordBubbles
        let _ = RGVoiceSettings.autoTranscribe
        let _ = RGVoiceSettings.autoTranscribeRoundVideos
        let _ = RGVoiceSettings.autoTranscribeFormat
        let _ = RGVoiceSettings.autoTranscribeTranslate
        let _ = RGVoiceSettings.autoTranscribeLanguage
        let _ = RGVoiceSettings.disableAutoplay
        let _ = RGVoiceSettings.builtInMicrophone
        let _ = RGVoiceSettings.keepMusicMirror
    }
}

/// An effect the voice recorder runs over every captured block before the waveform and the encoder
/// see it, so the real voice is never written anywhere. Created once per recording (recorder queue).
public protocol RGVoiceRecordingEffect: AnyObject {
    /// Mono Int16 samples, processed in place; the length never changes. Recorder queue.
    func process(_ samples: UnsafeMutablePointer<Int16>, count: Int, sampleRate: Int)
}

public enum RGVoiceRecordingHooks {
    /// Provider (first non-nil wins), asked when a voice message recording starts. RGVoice.
    public static let effect = RGHookPoint<() -> RGVoiceRecordingEffect?>("voice.recordingEffect")

    /// `ManagedAudioRecorderContext.init`. Without handlers: nil, upstream behaviour.
    public static func makeEffect() -> RGVoiceRecordingEffect? {
        if RGVoiceRecordingHooks.effect.isEmpty {
            return nil
        }
        for handler in RGVoiceRecordingHooks.effect.handlers {
            if let effect = handler() {
                return effect
            }
        }
        return nil
    }

    /// `SharedMediaPlayer.setActionAtEnd`: stop after a voice message / round video instead of
    /// playing the next unheard one.
    public static var disablesNextVoiceAutoplay: Bool {
        return RGVoiceSettings.disableAutoplay.value
    }
}

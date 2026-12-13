import Foundation
import RGCore
import RGFeaturesShared

/// Old RayGram keys → `voice.*`. Same bundle id, so the old UserDefaults are still there.
/// Not carried over (owner's decisions 2026-10-21): the transcription engine switches
/// (`FontCustomization.useTelegramServerTranscription`, SG `transcriptionBackend`), the voice clone
/// (`RG.voiceClone.*` and its model files), tempo and reverse (no longer parameters: one graph that never
/// changes the length, for voice messages, round videos and calls alike).
enum RGVoiceMigrations {
    static func register() {
        RGMigrations.registerGlobal(id: "voice.v1") { legacy in
            RGVoiceMigrations.migrateMorpher(legacy)
            RGVoiceMigrations.migrateEqualizer(legacy)
            RGVoiceMigrations.migrateTranscription(legacy)
            RGVoiceMigrations.migratePlayback(legacy)
            RGVoiceMigrations.dropRemoved(legacy)
        }
    }

    private static func clamp(_ value: Double, _ range: ClosedRange<Double>) -> Double {
        return min(range.upperBound, max(range.lowerBound, value))
    }

    private static func migrateMorpher(_ legacy: RGLegacyDefaults) {
        let presetIds: [Int: String] = [1: "anonymous", 2: "female", 3: "male", 4: "child", 5: "robot", 6: "custom"]
        let enabled = legacy.bool("VoiceMorpher.isEnabled") ?? false
        if let preset = legacy.int("VoiceMorpher.selectedPreset") {
            if let id = presetIds[preset] {
                RGVoiceSettings.morphPreset.set(id)
                RGVoiceSettings.morphEnabled.set(enabled)
            } else {
                // 0 = «off», 7 = the voice clone, which is not carried over: the changer stays off rather
                // than silently using another voice.
                RGVoiceSettings.morphEnabled.set(false)
            }
        }
        if let name = legacy.string("VoiceMorpher.customName") {
            RGVoiceSettings.customName.set(name)
        }
        if let value = legacy.double("VoiceMorpher.customPitchShift") {
            RGVoiceSettings.customPitch.set(RGVoiceMigrations.clamp(value / 100.0, -12.0 ... 12.0))
        }
        if let value = legacy.double("VoiceMorpher.customFormantShift") {
            RGVoiceSettings.customTimbre.set(RGVoiceMigrations.clamp(value / 1200.0 * 100.0, -100.0 ... 100.0))
        }
        let decibels: [(String, RGSetting<Double>)] = [
            ("VoiceMorpher.customBassEQ", RGVoiceSettings.customBass),
            ("VoiceMorpher.customMidEQ", RGVoiceSettings.customMid),
            ("VoiceMorpher.customTrebleEQ", RGVoiceSettings.customTreble),
            ("VoiceMorpher.customGain", RGVoiceSettings.customGain)
        ]
        for (key, setting) in decibels {
            if let value = legacy.double(key) {
                setting.set(RGVoiceMigrations.clamp(value, -12.0 ... 12.0))
            }
        }
        let percents: [(String, RGSetting<Double>)] = [
            ("VoiceMorpher.customDistortionAmount", RGVoiceSettings.customDistortion),
            ("VoiceMorpher.customReverbAmount", RGVoiceSettings.customReverb),
            ("VoiceMorpher.customDelayAmount", RGVoiceSettings.customEcho),
            ("VoiceMorpher.customCompression", RGVoiceSettings.customCompression),
            ("VoiceMorpher.customBreathiness", RGVoiceSettings.customBreathiness),
            ("VoiceMorpher.customChorusAmount", RGVoiceSettings.customChorus),
            ("VoiceMorpher.customFlangerAmount", RGVoiceSettings.customFlanger),
            ("VoiceMorpher.customVibratoDepth", RGVoiceSettings.customVibratoDepth),
            ("VoiceMorpher.customDryWetMix", RGVoiceSettings.customWet)
        ]
        for (key, setting) in percents {
            if let value = legacy.double(key) {
                setting.set(RGVoiceMigrations.clamp(value, 0.0 ... 100.0))
            }
        }
        if let value = legacy.double("VoiceMorpher.customVibratoRate") {
            RGVoiceSettings.customVibratoRate.set(RGVoiceMigrations.clamp(value, 0.0 ... 12.0))
        }
        if let value = legacy.double("VoiceMorpher.customRingModFreq") {
            RGVoiceSettings.customRingMod.set(RGVoiceMigrations.clamp(value, 0.0 ... 1000.0))
        }
        if let value = legacy.double("VoiceMorpher.customBitcrushBits") {
            RGVoiceSettings.customBitcrush.set(RGVoiceMigrations.clamp(value, 2.0 ... 16.0))
        }
        if let value = legacy.bool("VoiceMorpher.customPhoneFilter") {
            RGVoiceSettings.customTelephone.set(value)
        }
        let keys = ["isEnabled", "selectedPreset", "customName", "customPitchShift", "customRate", "customDistortionAmount", "customReverbAmount", "customDelayAmount", "customFormantShift", "customBassEQ", "customMidEQ", "customTrebleEQ", "customCompression", "customGain", "customVibratoRate", "customVibratoDepth", "customBreathiness", "customDryWetMix", "customChorusAmount", "customRingModFreq", "customBitcrushBits", "customFlangerAmount", "customPhoneFilter", "customReverseAudio"]
        for key in keys {
            legacy.removeLegacyKey("VoiceMorpher." + key)
        }
    }

    private static func migrateEqualizer(_ legacy: RGLegacyDefaults) {
        // The preset first, then the bands: choosing a preset rewrites the bands with its own gains
        // (RGVoiceEqualizer), so bands written before it were lost. Written after it, bands that
        // differ from the preset turn it into «Свой», as moving a band by hand does.
        if let preset = legacy.string("RG.eq.preset"), ["flat", "bass", "vocal", "treble", "custom"].contains(preset) {
            RGVoiceSettings.eqPreset.set(preset)
        }
        var hasGain = false
        for (index, setting) in RGVoiceSettings.eqBands.enumerated() {
            let key = "RG.eq.band.\(index)"
            if let value = legacy.double(key) {
                let clamped = RGVoiceMigrations.clamp(value, -12.0 ... 12.0)
                setting.set(clamped)
                hasGain = hasGain || abs(clamped) > 0.05
            }
            legacy.removeLegacyKey(key)
        }
        let audio = legacy.bool("RG.eq.voice")
        let round = legacy.bool("RG.eq.videoCircle")
        let video = legacy.bool("RG.eq.video")
        if audio != nil || round != nil || video != nil {
            RGVoiceSettings.eqAudio.set(audio ?? false)
            RGVoiceSettings.eqRoundVideos.set(round ?? false)
            RGVoiceSettings.eqVideos.set(video ?? false)
            // The old equalizer was «on» when some band had gain and some kind of media was ticked.
            RGVoiceSettings.eqEnabled.set(hasGain && ((audio ?? false) || (round ?? false) || (video ?? false)))
        }
        for key in ["RG.eq.voice", "RG.eq.videoCircle", "RG.eq.video", "RG.eq.preset"] {
            legacy.removeLegacyKey(key)
        }
    }

    private static func migrateTranscription(_ legacy: RGLegacyDefaults) {
        if let value = legacy.bool("MiscSettings.autoTranscribeOwnVoice") {
            RGVoiceSettings.autoTranscribe.set(value)
        }
        if let value = legacy.string("MiscSettings.voiceTranscriptionFormat"), let format = RGTranscriptionFormat(rawValue: value) {
            RGVoiceSettings.autoTranscribeFormat.set(format.rawValue)
        }
        if let value = legacy.bool("MiscSettings.autoTranscribeTranslate") {
            RGVoiceSettings.autoTranscribeTranslate.set(value)
        }
        if let value = legacy.string("MiscSettings.autoTranscribeTargetLanguage") {
            RGVoiceSettings.autoTranscribeLanguage.set(value)
        }
        for key in ["MiscSettings.autoTranscribeOwnVoice", "MiscSettings.voiceTranscriptionFormat", "MiscSettings.autoTranscribeTranslate", "MiscSettings.autoTranscribeTargetLanguage"] {
            legacy.removeLegacyKey(key)
        }
    }

    private static func migratePlayback(_ legacy: RGLegacyDefaults) {
        if let value = legacy.bool("disableNextVoiceAutoPlay") {
            RGVoiceSettings.disableAutoplay.set(value)
            legacy.removeLegacyKey("disableNextVoiceAutoPlay")
        }
        if let value = legacy.bool("forceBuiltInMic") {
            RGVoiceSettings.builtInMicrophone.set(value)
            legacy.removeLegacyKey("forceBuiltInMic")
        }
    }

    /// Keys and files of what is not carried over. The clone models were hundreds of megabytes in
    /// `Documents/voices`, in the iCloud backup: they are removed once, off the main thread.
    private static func dropRemoved(_ legacy: RGLegacyDefaults) {
        for key in ["FontCustomization.useTelegramServerTranscription", "transcriptionBackend", "RG.voiceClone.selectedVoiceId", "RG.voiceClone.cacheDiskLimitMB", "RG.voiceClone.catalog.json", "RG.voiceClone.catalogVersion", "RG.voiceClone.fetchedAt"] {
            legacy.removeLegacyKey(key)
        }
        DispatchQueue.global(qos: .utility).async {
            guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
                return
            }
            let voices = documents.appendingPathComponent("voices", isDirectory: true)
            if FileManager.default.fileExists(atPath: voices.path) {
                try? FileManager.default.removeItem(at: voices)
            }
        }
    }
}

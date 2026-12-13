import Foundation
import RGCore
import RGFeaturesShared
import RGVoiceDSP

/// The voice changer's presets. One parameter set drives the same C graph on all three paths
/// (voice messages, round videos, calls), so a preset sounds the same everywhere.
enum RGVoicePresetID: String, CaseIterable {
    case anonymous
    case female
    case male
    case child
    case robot
    case custom

    var title: String {
        switch self {
        case .anonymous:
            return RGAppStrings.Voice.Preset.anonymous
        case .female:
            return RGAppStrings.Voice.Preset.female
        case .male:
            return RGAppStrings.Voice.Preset.male
        case .child:
            return RGAppStrings.Voice.Preset.child
        case .robot:
            return RGAppStrings.Voice.Preset.robot
        case .custom:
            let name = RGVoiceSettings.customName.value.trimmingCharacters(in: .whitespacesAndNewlines)
            return name.isEmpty ? RGAppStrings.Voice.Preset.custom : name
        }
    }

    var subtitle: String {
        switch self {
        case .anonymous:
            return RGAppStrings.Voice.Preset.anonymousInfo
        case .female:
            return RGAppStrings.Voice.Preset.femaleInfo
        case .male:
            return RGAppStrings.Voice.Preset.maleInfo
        case .child:
            return RGAppStrings.Voice.Preset.childInfo
        case .robot:
            return RGAppStrings.Voice.Preset.robotInfo
        case .custom:
            return RGAppStrings.Voice.Preset.customInfo
        }
    }
}

/// Where a voice is changed. The anonymous mode (W3-2) overrides all three for its account.
enum RGVoiceScope {
    case voiceMessages
    case roundVideos
    case calls
}

enum RGVoicePresets {
    static func params(for preset: RGVoicePresetID) -> RGVoiceParams {
        var p = RGVoiceParams()
        RGVoiceParamsSetIdentity(&p)
        switch preset {
        case .anonymous:
            // Lower and darker, compressed, with breath and a slow random drift of the pitch: the drift is
            // the «hardening» against simply shifting the voice back, now in audible units.
            p.pitchSemitones = -3.5
            p.timbre = -0.35
            p.bassDb = 2.0
            p.trebleDb = -2.0
            p.distortion = 0.18
            p.reverbMix = 0.12
            p.reverbSize = 0.35
            p.jitter = 0.6
            p.breathiness = 0.15
            p.compression = 0.45
        case .female:
            p.pitchSemitones = 5.0
            p.timbre = 0.45
            p.trebleDb = 2.0
            p.reverbMix = 0.04
        case .male:
            p.pitchSemitones = -3.5
            p.timbre = -0.45
            p.bassDb = 3.0
            p.reverbMix = 0.03
        case .child:
            p.pitchSemitones = 7.0
            p.timbre = 0.65
            p.trebleDb = 3.0
            p.reverbMix = 0.05
        case .robot:
            p.ringModHz = 55.0
            p.ringModMix = 0.65
            p.distortion = 0.35
            p.bitcrushBits = 10.0
            p.telephone = 0.3
            p.reverbMix = 0.18
            p.reverbSize = 0.3
            p.echoMix = 0.12
            p.echoDelayMs = 70.0
            p.echoFeedback = 0.25
            p.compression = 0.5
        case .custom:
            p = RGVoicePresets.customParams()
        }
        return p
    }

    static func customParams() -> RGVoiceParams {
        var p = RGVoiceParams()
        RGVoiceParamsSetIdentity(&p)
        p.pitchSemitones = Float(RGVoiceSettings.customPitch.value)
        p.timbre = Float(RGVoiceSettings.customTimbre.value / 100.0)
        p.bassDb = Float(RGVoiceSettings.customBass.value)
        p.midDb = Float(RGVoiceSettings.customMid.value)
        p.trebleDb = Float(RGVoiceSettings.customTreble.value)
        p.gainDb = Float(RGVoiceSettings.customGain.value)
        p.distortion = Float(RGVoiceSettings.customDistortion.value / 100.0)
        p.reverbMix = Float(RGVoiceSettings.customReverb.value / 100.0)
        p.reverbSize = 0.5
        p.echoMix = Float(RGVoiceSettings.customEcho.value / 100.0)
        p.echoDelayMs = 180.0
        p.echoFeedback = 0.3
        p.compression = Float(RGVoiceSettings.customCompression.value / 100.0)
        p.breathiness = Float(RGVoiceSettings.customBreathiness.value / 100.0)
        p.chorus = Float(RGVoiceSettings.customChorus.value / 100.0)
        p.flanger = Float(RGVoiceSettings.customFlanger.value / 100.0)
        p.vibratoRateHz = Float(RGVoiceSettings.customVibratoRate.value)
        p.vibratoDepth = Float(RGVoiceSettings.customVibratoDepth.value / 100.0)
        p.ringModHz = Float(RGVoiceSettings.customRingMod.value)
        p.ringModMix = p.ringModHz > 0.0 ? 0.7 : 0.0
        p.bitcrushBits = Float(RGVoiceSettings.customBitcrush.value)
        p.telephone = RGVoiceSettings.customTelephone.value ? 1.0 : 0.0
        p.wet = Float(RGVoiceSettings.customWet.value / 100.0)
        return p
    }

    /// The selected preset (an unknown stored value falls back to the default, so the master switch
    /// always has something to apply — the old «on, but nothing chosen» state cannot happen).
    static var selectedPreset: RGVoicePresetID {
        return RGVoicePresetID(rawValue: RGVoiceSettings.morphPreset.value) ?? .anonymous
    }

    /// What to apply now on this path for this account, or nil (the sound stays untouched). Reads
    /// snapshots only. The anonymous mode wins over the user's own choice and needs no master switch.
    static func effectiveParams(scope: RGVoiceScope, account: RGAccountID?) -> RGVoiceParams? {
        if let account, let anonymous = RGAnonymousMode.voicePreset(for: account), let preset = RGVoicePresetID(rawValue: anonymous) {
            return RGVoicePresets.nonIdentity(RGVoicePresets.params(for: preset))
        }
        guard RGVoiceSettings.morphEnabled.value else {
            return nil
        }
        switch scope {
        case .voiceMessages:
            guard RGVoiceSettings.morphVoiceMessages.value else {
                return nil
            }
        case .roundVideos:
            guard RGVoiceSettings.morphRoundVideos.value else {
                return nil
            }
        case .calls:
            guard RGVoiceSettings.morphCalls.value else {
                return nil
            }
        }
        return RGVoicePresets.nonIdentity(RGVoicePresets.params(for: RGVoicePresets.selectedPreset))
    }

    static func nonIdentity(_ params: RGVoiceParams) -> RGVoiceParams? {
        var params = params
        return RGVoiceParamsIsIdentity(&params) ? nil : params
    }

    /// Byte image of a parameter set: equal sets need no new chain.
    static func fingerprint(_ params: RGVoiceParams?) -> Data? {
        guard var params else {
            return nil
        }
        return withUnsafeBytes(of: &params) { Data($0) }
    }
}

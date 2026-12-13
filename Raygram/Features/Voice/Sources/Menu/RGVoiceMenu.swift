import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import PromptUI
import RGCore
import RGSettingsMenu
import RGFeaturesShared

/// «Медиа и звонки › Голос». Section orders on the skeleton tab start at 300 (100 = preview, 200 = main).
enum RGVoiceMenu {
    static let customTab = RGMenuTabID("voice.custom")
    static let bandsTab = RGMenuTabID("voice.eqBands")

    static let morphSection = RGMenuSectionID("voice.morph")
    static let eqSection = RGMenuSectionID("voice.eq")
    static let transcriptionSection = RGMenuSectionID("voice.transcription")
    static let playbackSection = RGMenuSectionID("voice.playback")

    static func register() {
        RGVoiceMenu.registerPreview()
        RGVoiceMenu.registerMorph()
        RGVoiceMenu.registerCustomVoice()
        RGVoiceMenu.registerEqualizer()
        RGVoiceMenu.registerTranscription()
        RGVoiceMenu.registerPlayback()
    }

    private static func toggle(_ id: String, section: RGMenuSectionID, order: Int, setting: RGSetting<Bool>, title: @escaping () -> String, subtitle: (() -> String)? = nil, isVisible: ((RGMenuContext) -> Bool)? = nil, keywords: @escaping () -> [String] = { [] }) -> RGMenuRow {
        return RGMenuRow(id: id, section: section, order: order, title: title, subtitle: subtitle, kind: .toggle(.global(setting)), isVisible: isVisible, searchKeywords: keywords)
    }

    private static func slider(_ id: String, section: RGMenuSectionID, order: Int, setting: RGSetting<Double>, range: ClosedRange<Double>, step: Double, title: @escaping () -> String, format: @escaping (Double) -> String) -> RGMenuRow {
        return RGMenuRow(id: id, section: section, order: order, title: title, kind: .slider(.global(setting), range: range, step: step, format: format))
    }

    static func signed(_ value: Double, decimals: Bool = false) -> String {
        let rounded = decimals ? (value * 10.0).rounded() / 10.0 : value.rounded()
        let text: String
        if decimals && rounded.truncatingRemainder(dividingBy: 1.0) != 0.0 {
            text = String(format: "%.1f", abs(rounded))
        } else {
            text = String(Int(abs(rounded)))
        }
        if rounded > 0.0 {
            return "+" + text
        } else if rounded < 0.0 {
            return "−" + text
        }
        return text
    }

    static func percent(_ value: Double) -> String {
        return RGAppStrings.Voice.Unit.percent(value: String(Int(value.rounded())))
    }

    // MARK: Preview

    private static func registerPreview() {
        RGMenuRegistry.register(RGMenuRow(id: "voice.preview", section: .preview(of: .mediaVoice), order: 100, title: { "" }, kind: .preview(.custom(height: 138.0, make: { _ in
            return RGVoicePreviewView(frame: .zero)
        }))))
    }

    // MARK: Voice changer

    private static func registerMorph() {
        let screen = RGMenuScreenID.tab(.mediaVoice)
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGVoiceMenu.morphSection, screen: screen, order: 300, header: { RGAppStrings.Voice.Menu.morphHeader }, footer: { _ in
            return RGAppStrings.Voice.Menu.morphFooter
        }))
        let morphOn: (RGMenuContext) -> Bool = { _ in
            return RGVoiceSettings.morphEnabled.value
        }
        RGMenuRegistry.register(RGVoiceMenu.toggle("voice.morph.enabled", section: RGVoiceMenu.morphSection, order: 100, setting: RGVoiceSettings.morphEnabled, title: { RGAppStrings.Voice.Menu.morph }, subtitle: { RGAppStrings.Voice.Menu.morphInfo }, keywords: { [RGAppStrings.Voice.Menu.keywordMorph, RGAppStrings.Voice.Menu.keywordAnonymous] }))
        let presetOptions = RGVoicePresetID.allCases.map { preset in
            return RGMenuChoiceOption(value: preset.rawValue, title: { preset.title })
        }
        RGMenuRegistry.register(RGMenuRow(id: "voice.morph.preset", section: RGVoiceMenu.morphSection, order: 200, title: { RGAppStrings.Voice.Menu.preset }, subtitle: { RGVoicePresets.selectedPreset.subtitle }, kind: .choice(.global(RGVoiceSettings.morphPreset), options: presetOptions), searchKeywords: { [RGAppStrings.Voice.Menu.keywordMorph] }))
        RGMenuRegistry.register(RGVoiceMenu.toggle("voice.morph.voiceMessages", section: RGVoiceMenu.morphSection, order: 300, setting: RGVoiceSettings.morphVoiceMessages, title: { RGAppStrings.Voice.Menu.morphVoiceMessages }, subtitle: { RGAppStrings.Voice.Menu.morphVoiceMessagesInfo }, isVisible: morphOn))
        RGMenuRegistry.register(RGVoiceMenu.toggle("voice.morph.roundVideos", section: RGVoiceMenu.morphSection, order: 400, setting: RGVoiceSettings.morphRoundVideos, title: { RGAppStrings.Voice.Menu.morphRoundVideos }, isVisible: morphOn))
        RGMenuRegistry.register(RGVoiceMenu.toggle("voice.morph.calls", section: RGVoiceMenu.morphSection, order: 500, setting: RGVoiceSettings.morphCalls, title: { RGAppStrings.Voice.Menu.morphCalls }, subtitle: { RGAppStrings.Voice.Menu.morphCallsInfo }, isVisible: morphOn))
        RGMenuRegistry.register(tab: RGMenuTabDescriptor(id: RGVoiceMenu.customTab, parent: screen, title: { RGAppStrings.Voice.Custom.title }, topView: RGMenuTopView(content: .emoji("🎛"), text: { RGAppStrings.Voice.Custom.info }), searchKeywords: { [RGAppStrings.Voice.Menu.keywordMorph] }), linkIn: RGVoiceMenu.morphSection, order: 600, subtitle: { RGAppStrings.Voice.Menu.customInfo }, icon: .system("slider.horizontal.3"), label: { _ in
            return RGVoicePresets.selectedPreset == .custom ? RGAppStrings.Voice.Menu.selected : nil
        })

        // The anonymous mode (W3-2) offers the same presets; its choice overrides, nothing is rewritten.
        RGAnonymousMode.voicePresets.register({
            return RGVoicePresetID.allCases.map { preset in
                return RGAnonymousVoicePreset(id: preset.rawValue, title: { preset.title })
            }
        }, order: 100)
    }

    private static func registerCustomVoice() {
        let screen = RGMenuScreenID.tab(RGVoiceMenu.customTab)
        let pitch = RGMenuSectionID("voice.custom.pitch")
        let tone = RGMenuSectionID("voice.custom.tone")
        let effects = RGMenuSectionID("voice.custom.effects")
        let modulation = RGMenuSectionID("voice.custom.modulation")
        let mix = RGMenuSectionID("voice.custom.mix")
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .main(of: RGVoiceMenu.customTab), screen: screen, order: 200))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: pitch, screen: screen, order: 300, header: { RGAppStrings.Voice.Custom.pitchHeader }, footer: { _ in RGAppStrings.Voice.Custom.pitchFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: tone, screen: screen, order: 400, header: { RGAppStrings.Voice.Custom.toneHeader }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: effects, screen: screen, order: 500, header: { RGAppStrings.Voice.Custom.effectsHeader }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: modulation, screen: screen, order: 600, header: { RGAppStrings.Voice.Custom.modulationHeader }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: mix, screen: screen, order: 700, header: { RGAppStrings.Voice.Custom.mixHeader }, footer: { _ in RGAppStrings.Voice.Custom.mixFooter }))

        RGMenuRegistry.register(RGMenuRow(id: "voice.custom.name", section: .main(of: RGVoiceMenu.customTab), order: 100, title: { RGAppStrings.Voice.Custom.name }, kind: .action({ context in
            context.present(promptController(context: context.context, text: RGAppStrings.Voice.Custom.namePrompt, value: RGVoiceSettings.customName.value, characterLimit: 32, apply: { value in
                if let value {
                    RGVoiceSettings.customName.set(value.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }))
        }), label: { _ in
            let name = RGVoiceSettings.customName.value
            return name.isEmpty ? nil : name
        }))
        RGMenuRegistry.register(RGMenuRow(id: "voice.custom.use", section: .main(of: RGVoiceMenu.customTab), order: 200, title: { RGAppStrings.Voice.Custom.use }, kind: .action({ _ in
            RGVoiceSettings.morphPreset.set(RGVoicePresetID.custom.rawValue)
        }), isVisible: { _ in
            return RGVoicePresets.selectedPreset != .custom
        }))

        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.pitch", section: pitch, order: 100, setting: RGVoiceSettings.customPitch, range: -12.0 ... 12.0, step: 0.5, title: { RGAppStrings.Voice.Custom.pitch }, format: { value in
            return RGAppStrings.Voice.Unit.semitones(value: RGVoiceMenu.signed(value, decimals: true))
        }))
        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.timbre", section: pitch, order: 200, setting: RGVoiceSettings.customTimbre, range: -100.0 ... 100.0, step: 5.0, title: { RGAppStrings.Voice.Custom.timbre }, format: { value in
            return RGAppStrings.Voice.Unit.percent(value: RGVoiceMenu.signed(value))
        }))
        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.vibratoDepth", section: pitch, order: 300, setting: RGVoiceSettings.customVibratoDepth, range: 0.0 ... 100.0, step: 5.0, title: { RGAppStrings.Voice.Custom.vibratoDepth }, format: RGVoiceMenu.percent))
        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.vibratoRate", section: pitch, order: 400, setting: RGVoiceSettings.customVibratoRate, range: 0.0 ... 12.0, step: 0.5, title: { RGAppStrings.Voice.Custom.vibratoRate }, format: { value in
            return RGAppStrings.Voice.Eq.hertz(value: RGVoiceMenu.signed(value, decimals: true))
        }))

        let decibels: (Double) -> String = { value in
            return RGAppStrings.Voice.Unit.decibels(value: RGVoiceMenu.signed(value))
        }
        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.bass", section: tone, order: 100, setting: RGVoiceSettings.customBass, range: -12.0 ... 12.0, step: 1.0, title: { RGAppStrings.Voice.Custom.bass }, format: decibels))
        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.mid", section: tone, order: 200, setting: RGVoiceSettings.customMid, range: -12.0 ... 12.0, step: 1.0, title: { RGAppStrings.Voice.Custom.mid }, format: decibels))
        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.treble", section: tone, order: 300, setting: RGVoiceSettings.customTreble, range: -12.0 ... 12.0, step: 1.0, title: { RGAppStrings.Voice.Custom.treble }, format: decibels))
        RGMenuRegistry.register(RGVoiceMenu.toggle("voice.custom.telephone", section: tone, order: 400, setting: RGVoiceSettings.customTelephone, title: { RGAppStrings.Voice.Custom.telephone }))

        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.distortion", section: effects, order: 100, setting: RGVoiceSettings.customDistortion, range: 0.0 ... 100.0, step: 5.0, title: { RGAppStrings.Voice.Custom.distortion }, format: RGVoiceMenu.percent))
        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.reverb", section: effects, order: 200, setting: RGVoiceSettings.customReverb, range: 0.0 ... 100.0, step: 5.0, title: { RGAppStrings.Voice.Custom.reverb }, format: RGVoiceMenu.percent))
        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.echo", section: effects, order: 300, setting: RGVoiceSettings.customEcho, range: 0.0 ... 100.0, step: 5.0, title: { RGAppStrings.Voice.Custom.echo }, format: RGVoiceMenu.percent))
        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.breathiness", section: effects, order: 400, setting: RGVoiceSettings.customBreathiness, range: 0.0 ... 100.0, step: 5.0, title: { RGAppStrings.Voice.Custom.breathiness }, format: RGVoiceMenu.percent))
        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.compression", section: effects, order: 500, setting: RGVoiceSettings.customCompression, range: 0.0 ... 100.0, step: 5.0, title: { RGAppStrings.Voice.Custom.compression }, format: RGVoiceMenu.percent))

        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.chorus", section: modulation, order: 100, setting: RGVoiceSettings.customChorus, range: 0.0 ... 100.0, step: 5.0, title: { RGAppStrings.Voice.Custom.chorus }, format: RGVoiceMenu.percent))
        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.flanger", section: modulation, order: 200, setting: RGVoiceSettings.customFlanger, range: 0.0 ... 100.0, step: 5.0, title: { RGAppStrings.Voice.Custom.flanger }, format: RGVoiceMenu.percent))
        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.ringMod", section: modulation, order: 300, setting: RGVoiceSettings.customRingMod, range: 0.0 ... 1000.0, step: 10.0, title: { RGAppStrings.Voice.Custom.ringMod }, format: { value in
            return value < 1.0 ? RGAppStrings.Voice.Unit.off : RGAppStrings.Voice.Eq.hertz(value: String(Int(value.rounded())))
        }))
        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.bitcrush", section: modulation, order: 400, setting: RGVoiceSettings.customBitcrush, range: 2.0 ... 16.0, step: 1.0, title: { RGAppStrings.Voice.Custom.bitcrush }, format: { value in
            return value >= 15.5 ? RGAppStrings.Voice.Unit.off : RGAppStrings.Voice.Unit.bits(value: String(Int(value.rounded())))
        }))

        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.gain", section: mix, order: 100, setting: RGVoiceSettings.customGain, range: -12.0 ... 12.0, step: 1.0, title: { RGAppStrings.Voice.Custom.gain }, format: decibels))
        RGMenuRegistry.register(RGVoiceMenu.slider("voice.custom.wet", section: mix, order: 200, setting: RGVoiceSettings.customWet, range: 0.0 ... 100.0, step: 5.0, title: { RGAppStrings.Voice.Custom.wet }, format: RGVoiceMenu.percent))
        RGMenuRegistry.register(RGMenuRow(id: "voice.custom.reset", section: mix, order: 300, title: { RGAppStrings.Voice.Custom.reset }, kind: .action({ _ in
            RGVoiceMenu.resetCustomVoice()
        }), isDestructive: true))
    }

    private static func resetCustomVoice() {
        RGVoiceSettings.customPitch.reset()
        RGVoiceSettings.customTimbre.reset()
        RGVoiceSettings.customBass.reset()
        RGVoiceSettings.customMid.reset()
        RGVoiceSettings.customTreble.reset()
        RGVoiceSettings.customGain.reset()
        RGVoiceSettings.customDistortion.reset()
        RGVoiceSettings.customReverb.reset()
        RGVoiceSettings.customEcho.reset()
        RGVoiceSettings.customCompression.reset()
        RGVoiceSettings.customBreathiness.reset()
        RGVoiceSettings.customChorus.reset()
        RGVoiceSettings.customFlanger.reset()
        RGVoiceSettings.customVibratoDepth.reset()
        RGVoiceSettings.customVibratoRate.reset()
        RGVoiceSettings.customRingMod.reset()
        RGVoiceSettings.customBitcrush.reset()
        RGVoiceSettings.customTelephone.reset()
        RGVoiceSettings.customWet.reset()
    }

    // MARK: Equalizer

    private static func registerEqualizer() {
        let screen = RGMenuScreenID.tab(.mediaVoice)
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGVoiceMenu.eqSection, screen: screen, order: 400, header: { RGAppStrings.Voice.Eq.header }, footer: { _ in RGAppStrings.Voice.Eq.footer }))
        let eqOn: (RGMenuContext) -> Bool = { _ in
            return RGVoiceSettings.eqEnabled.value
        }
        RGMenuRegistry.register(RGVoiceMenu.toggle("voice.eq.enabled", section: RGVoiceMenu.eqSection, order: 100, setting: RGVoiceSettings.eqEnabled, title: { RGAppStrings.Voice.Eq.enabled }, keywords: { [RGAppStrings.Voice.Eq.keyword] }))
        let presetOptions = RGVoiceEqualizer.Preset.allCases.map { preset in
            return RGMenuChoiceOption(value: preset.rawValue, title: { preset.title })
        }
        RGMenuRegistry.register(RGMenuRow(id: "voice.eq.preset", section: RGVoiceMenu.eqSection, order: 200, title: { RGAppStrings.Voice.Eq.preset }, kind: .choice(.global(RGVoiceSettings.eqPreset), options: presetOptions), isVisible: eqOn, searchKeywords: { [RGAppStrings.Voice.Eq.keyword] }))
        RGMenuRegistry.register(tab: RGMenuTabDescriptor(id: RGVoiceMenu.bandsTab, parent: screen, title: { RGAppStrings.Voice.Eq.bandsTitle }, topView: RGMenuTopView(content: .emoji("🎚"), text: { RGAppStrings.Voice.Eq.bandsInfo }), searchKeywords: { [RGAppStrings.Voice.Eq.keyword] }), linkIn: RGVoiceMenu.eqSection, order: 300, subtitle: { RGAppStrings.Voice.Eq.bandsSubtitle }, icon: .system("slider.vertical.3"), label: { _ in
            return RGVoiceSettings.eqEnabled.value ? RGVoiceEqualizer.Preset(rawValue: RGVoiceSettings.eqPreset.value)?.title : nil
        })
        RGMenuRegistry.register(RGVoiceMenu.toggle("voice.eq.audio", section: RGVoiceMenu.eqSection, order: 400, setting: RGVoiceSettings.eqAudio, title: { RGAppStrings.Voice.Eq.audio }, isVisible: eqOn))
        RGMenuRegistry.register(RGVoiceMenu.toggle("voice.eq.roundVideos", section: RGVoiceMenu.eqSection, order: 500, setting: RGVoiceSettings.eqRoundVideos, title: { RGAppStrings.Voice.Eq.roundVideos }, isVisible: eqOn))
        RGMenuRegistry.register(RGVoiceMenu.toggle("voice.eq.videos", section: RGVoiceMenu.eqSection, order: 600, setting: RGVoiceSettings.eqVideos, title: { RGAppStrings.Voice.Eq.videos }, isVisible: eqOn))

        let decibels: (Double) -> String = { value in
            return RGAppStrings.Voice.Unit.decibels(value: RGVoiceMenu.signed(value))
        }
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: .main(of: RGVoiceMenu.bandsTab), screen: .tab(RGVoiceMenu.bandsTab), order: 200, footer: { _ in RGAppStrings.Voice.Eq.bandsFooter }))
        for (index, setting) in RGVoiceSettings.eqBands.enumerated() {
            RGMenuRegistry.register(RGVoiceMenu.slider("voice.eq.band\(index)", section: .main(of: RGVoiceMenu.bandsTab), order: 100 + index * 100, setting: setting, range: -12.0 ... 12.0, step: 1.0, title: { RGVoiceEqualizer.bandTitle(index) }, format: decibels))
        }
    }

    // MARK: Transcription

    private static func registerTranscription() {
        let screen = RGMenuScreenID.tab(.mediaVoice)
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGVoiceMenu.transcriptionSection, screen: screen, order: 500, header: { RGAppStrings.Voice.Transcription.header }, footer: { context in
            return context.context.isPremium ? RGAppStrings.Voice.Transcription.footerPremium : RGAppStrings.Voice.Transcription.footerApple
        }))
        let autoOn: (RGMenuContext) -> Bool = { _ in
            return RGVoiceSettings.autoTranscribe.value
        }
        RGMenuRegistry.register(RGVoiceMenu.toggle("voice.wordBubbles", section: RGVoiceMenu.transcriptionSection, order: 100, setting: RGVoiceSettings.wordBubbles, title: { RGAppStrings.Voice.Transcription.wordBubbles }, subtitle: { RGAppStrings.Voice.Transcription.wordBubblesInfo }, keywords: { [RGAppStrings.Voice.Transcription.keyword] }))
        RGMenuRegistry.register(RGVoiceMenu.toggle("voice.autoTranscribe.enabled", section: RGVoiceMenu.transcriptionSection, order: 200, setting: RGVoiceSettings.autoTranscribe, title: { RGAppStrings.Voice.AutoTranscribe.enabled }, subtitle: { RGAppStrings.Voice.AutoTranscribe.enabledInfo }, keywords: { [RGAppStrings.Voice.Transcription.keyword] }))
        RGMenuRegistry.register(RGVoiceMenu.toggle("voice.autoTranscribe.roundVideos", section: RGVoiceMenu.transcriptionSection, order: 300, setting: RGVoiceSettings.autoTranscribeRoundVideos, title: { RGAppStrings.Voice.AutoTranscribe.roundVideos }, isVisible: autoOn))
        let formatOptions = RGTranscriptionFormat.allCases.map { format in
            return RGMenuChoiceOption(value: format.rawValue, title: { format.title })
        }
        RGMenuRegistry.register(RGMenuRow(id: "voice.autoTranscribe.format", section: RGVoiceMenu.transcriptionSection, order: 400, title: { RGAppStrings.Voice.AutoTranscribe.format }, subtitle: { RGAppStrings.Voice.AutoTranscribe.formatExample(format: (RGTranscriptionFormat(rawValue: RGVoiceSettings.autoTranscribeFormat.value) ?? .quote).title) }, kind: .choice(.global(RGVoiceSettings.autoTranscribeFormat), options: formatOptions), isVisible: autoOn))
        RGMenuRegistry.register(RGVoiceMenu.toggle("voice.autoTranscribe.translate", section: RGVoiceMenu.transcriptionSection, order: 500, setting: RGVoiceSettings.autoTranscribeTranslate, title: { RGAppStrings.Voice.AutoTranscribe.translate }, isVisible: autoOn))
        var languageOptions = [RGMenuChoiceOption(value: "", title: { RGAppStrings.Voice.AutoTranscribe.languageTelegram })]
        for code in RGVoiceMenu.translationLanguages {
            languageOptions.append(RGMenuChoiceOption(value: code, title: { RGVoiceMenu.languageName(code) }))
        }
        RGMenuRegistry.register(RGMenuRow(id: "voice.autoTranscribe.language", section: RGVoiceMenu.transcriptionSection, order: 600, title: { RGAppStrings.Voice.AutoTranscribe.language }, kind: .choice(.global(RGVoiceSettings.autoTranscribeLanguage), options: languageOptions), isVisible: { _ in
            return RGVoiceSettings.autoTranscribe.value && RGVoiceSettings.autoTranscribeTranslate.value
        }))
    }

    /// Language codes of the translation target (names come from the system, in RayGram's language).
    static let translationLanguages = ["en", "ru", "uk", "be", "kk", "uz", "de", "fr", "es", "it", "pt", "pl", "tr", "ar", "fa", "he", "hi", "id", "ja", "ko", "zh"]

    static func languageName(_ code: String) -> String {
        let locale = Locale(identifier: RGLocalization.shared.languageCode)
        guard let name = locale.localizedString(forLanguageCode: code) else {
            return code
        }
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    // MARK: Playback and recording

    private static func registerPlayback() {
        let screen = RGMenuScreenID.tab(.mediaVoice)
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGVoiceMenu.playbackSection, screen: screen, order: 600, header: { RGAppStrings.Voice.Playback.header }, footer: { _ in RGAppStrings.Voice.Playback.footer }))
        RGMenuRegistry.register(RGVoiceMenu.toggle("voice.disableAutoplay", section: RGVoiceMenu.playbackSection, order: 100, setting: RGVoiceSettings.disableAutoplay, title: { RGAppStrings.Voice.Playback.disableAutoplay }, subtitle: { RGAppStrings.Voice.Playback.disableAutoplayInfo }))
        RGMenuRegistry.register(RGVoiceMenu.toggle("voice.builtInMicrophone", section: RGVoiceMenu.playbackSection, order: 200, setting: RGVoiceSettings.builtInMicrophone, title: { RGAppStrings.Voice.Playback.builtInMicrophone }, subtitle: { RGAppStrings.Voice.Playback.builtInMicrophoneInfo }, keywords: { [RGAppStrings.Voice.Playback.keywordMicrophone] }))
        RGMenuRegistry.register(RGVoiceMenu.toggle("voice.keepMusic", section: RGVoiceMenu.playbackSection, order: 300, setting: RGVoiceSettings.keepMusicMirror, title: { RGAppStrings.Voice.Playback.keepMusic }, subtitle: { RGAppStrings.Voice.Playback.keepMusicInfo }))
    }
}

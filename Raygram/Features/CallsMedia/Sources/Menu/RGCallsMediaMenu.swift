import Foundation
import UIKit
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import AccountContext
import ItemListUI
import PresentationDataUtils
import RGCore
import RGSettingsMenu

/// The zone's menu: «Медиа и звонки › Звонки / Загрузки и качество» and the «Субтитры к видео»
/// section of «Сообщения › Перевод». Section orders on the skeleton tabs start at 300 (100 and 200
/// are the skeleton's preview and main sections); masks in calls (W3-2) use 800+. «Лента» and the
/// music status were removed by the owner on 2026-10-27 (with their tab «Лента и музыка»).
enum RGCallsMediaMenu {
    static let recordingsTab = RGMenuTabID("calls.recordings")
    static let soundsTab = RGMenuTabID("calls.sounds")

    static func register() {
        RGCallsMediaMenu.registerCalls()
        RGCallsMediaMenu.registerDownloads()
        RGCallsMediaMenu.registerSubtitles()
    }

    private static func toggle(_ id: String, section: RGMenuSectionID, order: Int, setting: RGSetting<Bool>, title: @escaping () -> String, subtitle: (() -> String)? = nil, isVisible: ((RGMenuContext) -> Bool)? = nil, keywords: @escaping () -> [String] = { [] }) -> RGMenuRow {
        return RGMenuRow(id: id, section: section, order: order, title: title, subtitle: subtitle, kind: .toggle(.global(setting)), isVisible: isVisible, searchKeywords: keywords)
    }

    // MARK: Calls

    private static func registerCalls() {
        let screen = RGMenuScreenID.tab(.mediaCalls)
        let recording = RGMenuSectionID("calls.recording")
        let microphone = RGMenuSectionID("calls.microphone")
        let callScreen = RGMenuSectionID("calls.screen")
        let sounds = RGMenuSectionID("calls.soundboard")
        let network = RGMenuSectionID("calls.network")

        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: recording, screen: screen, order: 300, header: { RGAppStrings.Calls.Menu.recordingHeader }, footer: { _ in RGAppStrings.Calls.Menu.recordingFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: microphone, screen: screen, order: 400, header: { RGAppStrings.Calls.Menu.microphoneHeader }, footer: { _ in RGAppStrings.Calls.Menu.silentMuteFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: callScreen, screen: screen, order: 500, header: { RGAppStrings.Calls.Menu.screenHeader }, footer: { _ in RGAppStrings.Calls.Menu.screenFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: sounds, screen: screen, order: 600, header: { RGAppStrings.Calls.Menu.soundboardHeader }, footer: { _ in RGAppStrings.Calls.Menu.soundboardFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: network, screen: screen, order: 700, header: { RGAppStrings.Calls.Menu.networkHeader }, footer: { _ in RGAppStrings.Calls.Menu.forceTcpFooter }))

        let isRecording: (RGMenuContext) -> Bool = { _ in
            return RGCallsMediaSettings.recordingMode.isOn
        }
        // One choice instead of «аудиозвонки» + «видеозвонки» (2026-10-27).
        RGMenuRegistry.register(RGMenuRow(id: "calls.record", section: recording, order: 100, title: { RGAppStrings.Calls.Menu.record }, subtitle: { RGAppStrings.Calls.Menu.recordInfo }, kind: .choice(.global(RGCallsMediaSettings.recordCalls), options: [
            RGMenuChoiceOption(value: RGCallRecordingMode.off.rawValue, title: { RGAppStrings.Calls.Menu.recordOff }),
            RGMenuChoiceOption(value: RGCallRecordingMode.audio.rawValue, title: { RGAppStrings.Calls.Menu.recordAudioOnly }),
            RGMenuChoiceOption(value: RGCallRecordingMode.audioAndVideo.rawValue, title: { RGAppStrings.Calls.Menu.recordAudioAndVideo })
        ]), searchKeywords: { [RGAppStrings.Calls.Menu.keywordRecording] }))
        RGMenuRegistry.register(toggle("calls.recordOwnVoice", section: recording, order: 200, setting: RGCallsMediaSettings.recordOwnVoice, title: { RGAppStrings.Calls.Menu.recordOwnVoice }, isVisible: isRecording))
        RGMenuRegistry.register(tab: RGMenuTabDescriptor(id: RGCallsMediaMenu.recordingsTab, parent: screen, title: { RGAppStrings.Calls.Recordings.title }, makeScreen: { context in
            return rgMakeCallRecordingsScreen(menuContext: context)
        }), linkIn: recording, order: 400, subtitle: { RGAppStrings.Calls.Menu.recordingsInfo }, icon: .bundle("Chat/Context Menu/VoiceChat"), label: { context in
            return RGAppStrings.Calls.Menu.recordingsCount(count: RGCallsMediaSettings.recordings.value(for: context.accountID).count)
        })

        RGMenuRegistry.register(toggle("calls.silentMute", section: microphone, order: 100, setting: RGCallsMediaSettings.silentMute, title: { RGAppStrings.Calls.Menu.silentMute }, subtitle: { RGAppStrings.Calls.Menu.silentMuteInfo }))

        RGMenuRegistry.register(toggle("calls.disableRating", section: callScreen, order: 100, setting: RGCallsMediaSettings.disableRating, title: { RGAppStrings.Calls.Menu.disableRating }))
        RGMenuRegistry.register(toggle("calls.statsOverlay", section: callScreen, order: 200, setting: RGCallsMediaSettings.statsOverlay, title: { RGAppStrings.Calls.Menu.statsOverlay }, subtitle: { RGAppStrings.Calls.Menu.statsOverlayInfo }))

        let soundboardOn: (RGMenuContext) -> Bool = { _ in
            return RGCallsMediaSettings.soundboard.value
        }
        RGMenuRegistry.register(toggle("calls.soundboard", section: sounds, order: 100, setting: RGCallsMediaSettings.soundboard, title: { RGAppStrings.Calls.Menu.soundboard }, keywords: { [RGAppStrings.Calls.Menu.keywordSounds] }))
        RGMenuRegistry.register(RGMenuRow(id: "calls.soundboardVolume", section: sounds, order: 200, title: { RGAppStrings.Calls.Menu.soundboardVolume }, kind: .slider(.global(RGCallsMediaSettings.soundboardVolume), range: 0.1 ... 1.0, step: 0.05, format: { value in
            return "\(Int((value * 100.0).rounded())) %"
        }), isVisible: soundboardOn))
        RGMenuRegistry.register(toggle("calls.soundboardDuck", section: sounds, order: 300, setting: RGCallsMediaSettings.soundboardDuck, title: { RGAppStrings.Calls.Menu.soundboardDuck }, subtitle: { RGAppStrings.Calls.Menu.soundboardDuckInfo }, isVisible: soundboardOn))
        RGMenuRegistry.register(tab: RGMenuTabDescriptor(id: RGCallsMediaMenu.soundsTab, parent: screen, title: { RGAppStrings.Calls.Sounds.title }, makeScreen: { context in
            return rgMakeSoundLibraryScreen(menuContext: context)
        }), linkIn: sounds, order: 400, subtitle: { RGAppStrings.Calls.Menu.soundsInfo }, icon: .bundle("Chat/Context Menu/AddMusic"), label: { _ in
            return RGAppStrings.Calls.Menu.soundsCount(count: RGCallsMediaSettings.soundboardItems.value.count)
        })

        RGMenuRegistry.register(toggle("calls.forceTcp", section: network, order: 100, setting: RGCallsMediaSettings.forceTcp, title: { RGAppStrings.Calls.Menu.forceTcp }))
    }

    // MARK: Downloads and quality

    private static func registerDownloads() {
        let screen = RGMenuScreenID.tab(.mediaDownloads)
        let status = RGMenuSectionID("downloads.status")
        let boost = RGMenuSectionID("downloads.boost")
        let photos = RGMenuSectionID("downloads.photos")
        let gallery = RGMenuSectionID("downloads.gallery")

        RGMenuRegistry.register(RGMenuRow(id: "downloads.preview", section: .preview(of: .mediaDownloads), order: 100, title: { "" }, kind: .preview(.miniChatList(RGMiniChatListConfiguration(scope: "downloads", height: 152.0, rows: { _ in
            var rows = Array(RGPreviewChatListRow.samples().prefix(2))
            if RGCallsMediaSettings.statusInChatList.value, !rows.isEmpty {
                rows[0].text = "⬇︎ " + RGAppStrings.Downloads.Preview.fileName + " · 42 %"
                rows[0].isTyping = false
            }
            return rows
        })))))

        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: status, screen: screen, order: 300, header: { RGAppStrings.Downloads.Menu.statusHeader }, footer: { _ in RGAppStrings.Downloads.Menu.statusFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: boost, screen: screen, order: 400, header: { RGAppStrings.Downloads.Menu.boostHeader }, footer: { _ in RGAppStrings.Downloads.Menu.boostFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: photos, screen: screen, order: 500, header: { RGAppStrings.Downloads.Menu.photosHeader }, footer: { _ in RGAppStrings.Downloads.Menu.photosFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: gallery, screen: screen, order: 600, header: { RGAppStrings.Downloads.Menu.galleryHeader }, footer: { _ in RGAppStrings.Downloads.Menu.galleryFooter }))

        RGMenuRegistry.register(toggle("downloads.statusInChatList", section: status, order: 100, setting: RGCallsMediaSettings.statusInChatList, title: { RGAppStrings.Downloads.Menu.statusInChatList }))
        RGMenuRegistry.register(toggle("downloads.statusInChat", section: status, order: 200, setting: RGCallsMediaSettings.statusInChat, title: { RGAppStrings.Downloads.Menu.statusInChat }))

        // Both boosts ask once before they switch on: the server may answer with flood waits.
        RGMenuRegistry.register(RGMenuRow(id: "downloads.uploadBoost", section: boost, order: 100, title: { RGAppStrings.Downloads.Menu.uploadBoost }, kind: .custom({ context in
            return ItemListSwitchItem(presentationData: context.itemListPresentationData, systemStyle: .glass, title: RGAppStrings.Downloads.Menu.uploadBoost, value: RGCallsMediaSettings.uploadBoost.value, enableInteractiveChanges: false, maximumNumberOfLines: 2, sectionId: context.sectionId, style: .blocks, updated: { value in
                if value {
                    RGCallsMediaMenu.confirmBoost(context: context, apply: {
                        RGCallsMediaSettings.uploadBoost.set(true)
                    })
                } else {
                    RGCallsMediaSettings.uploadBoost.set(false)
                }
            })
        }), searchKeywords: { [RGAppStrings.Downloads.Menu.keywordSpeed] }))
        RGMenuRegistry.register(RGMenuRow(id: "downloads.downloadBoost", section: boost, order: 200, title: { RGAppStrings.Downloads.Menu.downloadBoost }, kind: .action({ context in
            RGCallsMediaMenu.chooseDownloadBoost(context: context)
        }), searchKeywords: { [RGAppStrings.Downloads.Menu.keywordSpeed] }, label: { _ in
            return RGCallsMediaMenu.downloadBoostTitle(RGDownloadBoostMode(rawValue: RGCallsMediaSettings.downloadBoost.value) ?? .off)
        }))

        var qualityOptions = [RGMenuChoiceOption(value: "", title: { RGAppStrings.Downloads.Menu.photoQualityDefault })]
        for value in ["60", "70", "80", "90", "100"] {
            qualityOptions.append(RGMenuChoiceOption(value: value, title: { value + " %" }))
        }
        RGMenuRegistry.register(RGMenuRow(id: "downloads.photoQuality", section: photos, order: 100, title: { RGAppStrings.Downloads.Menu.photoQuality }, kind: .choice(.global(RGCallsMediaSettings.photoQuality), options: qualityOptions)))
        RGMenuRegistry.register(toggle("downloads.largePhotos", section: photos, order: 200, setting: RGCallsMediaSettings.largePhotos, title: { RGAppStrings.Downloads.Menu.largePhotos }, subtitle: { RGAppStrings.Downloads.Menu.largePhotosInfo }))

        RGMenuRegistry.register(toggle("gallery.copyPhoto", section: gallery, order: 100, setting: RGCallsMediaSettings.copyPhotoItem, title: { RGAppStrings.Gallery.Menu.copyPhoto }))
        RGMenuRegistry.register(toggle("gallery.airPlay", section: gallery, order: 200, setting: RGCallsMediaSettings.airPlayItem, title: { RGAppStrings.Gallery.Menu.airPlay }, subtitle: { RGAppStrings.Gallery.Menu.airPlayInfo }))
    }

    private static func confirmBoost(context: RGMenuContext, apply: @escaping () -> Void) {
        let presentationData = context.presentationData
        context.present(textAlertController(context: context.context, title: RGAppStrings.Downloads.Boost.warningTitle, text: RGAppStrings.Downloads.Boost.warningText, actions: [
            TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
            TextAlertAction(type: .defaultAction, title: RGAppStrings.Downloads.Boost.warningConfirm, action: {
                apply()
            })
        ]))
    }

    private static func downloadBoostTitle(_ mode: RGDownloadBoostMode) -> String {
        switch mode {
        case .off:
            return RGAppStrings.Downloads.Boost.off
        case .medium:
            return RGAppStrings.Downloads.Boost.medium
        case .maximum:
            return RGAppStrings.Downloads.Boost.maximum
        }
    }

    private static func chooseDownloadBoost(context: RGMenuContext) {
        let current = RGDownloadBoostMode(rawValue: RGCallsMediaSettings.downloadBoost.value) ?? .off
        var actions: [(title: String, isDestructive: Bool, action: () -> Void)] = []
        for mode in [RGDownloadBoostMode.off, .medium, .maximum] {
            let title = (mode == current ? "✓ " : "") + RGCallsMediaMenu.downloadBoostTitle(mode)
            actions.append((title, false, {
                if mode == .off || current != .off {
                    RGCallsMediaSettings.downloadBoost.set(mode.rawValue)
                } else {
                    RGCallsMediaMenu.confirmBoost(context: context, apply: {
                        RGCallsMediaSettings.downloadBoost.set(mode.rawValue)
                    })
                }
            }))
        }
        rgPresentMediaActionSheet(context: context.context, title: RGAppStrings.Downloads.Menu.downloadBoost, actions: actions, present: { context.present($0) })
    }

    // MARK: Subtitles

    private static func registerSubtitles() {
        let section = RGMenuSectionID("subtitles.main")
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: section, screen: .tab(.messagesTranslation), order: 400, header: { RGAppStrings.Subtitles.Menu.header }, footer: { _ in RGAppStrings.Subtitles.Menu.footer }))
        RGMenuRegistry.register(toggle("subtitles.enabled", section: section, order: 100, setting: RGCallsMediaSettings.subtitles, title: { RGAppStrings.Subtitles.Menu.enabled }, subtitle: { RGAppStrings.Subtitles.Menu.enabledInfo }, keywords: { [RGAppStrings.Subtitles.Menu.keyword] }))
        RGMenuRegistry.register(toggle("subtitles.translate", section: section, order: 200, setting: RGCallsMediaSettings.subtitlesTranslate, title: { RGAppStrings.Subtitles.Menu.translate }, isVisible: { _ in RGCallsMediaSettings.subtitles.value }))
        var options = [RGMenuChoiceOption(value: "", title: { RGAppStrings.Subtitles.Menu.languageAuto })]
        for code in ["en", "ru", "uk", "be", "kk", "de", "fr", "es", "it", "pt", "pl", "tr", "ar", "fa", "he", "hi", "zh", "ja", "ko"] {
            options.append(RGMenuChoiceOption(value: code, title: {
                // Language names come from the system in the language of the interface.
                let interface = Locale(identifier: RGLocalization.shared.languageCode)
                return interface.localizedString(forLanguageCode: code) ?? code
            }))
        }
        RGMenuRegistry.register(RGMenuRow(id: "subtitles.language", section: section, order: 300, title: { RGAppStrings.Subtitles.Menu.language }, kind: .choice(.global(RGCallsMediaSettings.subtitlesLanguage), options: options), isVisible: { _ in RGCallsMediaSettings.subtitles.value && RGCallsMediaSettings.subtitlesTranslate.value }))
    }
}

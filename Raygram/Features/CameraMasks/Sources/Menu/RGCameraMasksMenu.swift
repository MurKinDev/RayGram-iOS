import Foundation
import UIKit
import Display
import TelegramCore
import AccountContext
import PromptUI
import PresentationDataUtils
import RGCore
import RGSettingsMenu
import RGCameraPipeline
import RGFeaturesShared

/// Menu rows of the zone: «Медиа и звонки › Кружки и камера» (masks, round video settings, gallery,
/// photo watermark), the «Маски и камера» section of «Звонки», «Приватность › Анонимный режим».
/// Every row is a binding to a registry setting: writing it rebuilds the screen, nothing else.
enum RGCameraMasksMenu {
    static let tab = RGMenuTabID.mediaCameraVideoMessages

    static let sectionQuality = RGMenuSectionID("media.cameraVideoMessages.quality")
    static let sectionCamera = RGMenuSectionID("media.cameraVideoMessages.camera")
    static let sectionRecording = RGMenuSectionID("media.cameraVideoMessages.recording")
    static let sectionSound = RGMenuSectionID("media.cameraVideoMessages.sound")
    static let sectionWatermark = RGMenuSectionID("media.cameraVideoMessages.watermark")
    static let sectionGallery = RGMenuSectionID("media.cameraVideoMessages.gallery")
    static let sectionPhotoWatermark = RGMenuSectionID("media.cameraVideoMessages.photoWatermark")
    static let sectionReset = RGMenuSectionID("media.cameraVideoMessages.reset")
    static let sectionCalls = RGMenuSectionID("media.calls.cameraMasks")

    static let masksTab = RGMenuTabID("cameraMasks.masks")
    static let studioTab = RGMenuTabID("cameraMasks.studio")
    static let virtualCameraTab = RGMenuTabID("cameraMasks.virtualCamera")

    static func register() {
        RGCameraMasksMenu.registerSections()
        RGCameraMasksMenu.registerPreview()
        RGCameraMasksMenu.registerMasks()
        RGCameraMasksMenu.registerQuality()
        RGCameraMasksMenu.registerCamera()
        RGCameraMasksMenu.registerRecording()
        RGCameraMasksMenu.registerSound()
        RGCameraMasksMenu.registerWatermark()
        RGCameraMasksMenu.registerGallery()
        RGCameraMasksMenu.registerPhotoWatermark()
        RGCameraMasksMenu.registerReset()
        RGCameraMasksMenu.registerCalls()
        RGCameraMasksMenu.registerAnonymousMode()
    }

    private static func registerSections() {
        let screen = RGMenuScreenID.tab(RGCameraMasksMenu.tab)
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGCameraMasksMenu.sectionQuality, screen: screen, order: 300, header: { RGAppStrings.CameraMasks.Round.Section.quality }, footer: { _ in RGAppStrings.CameraMasks.Round.qualityFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGCameraMasksMenu.sectionCamera, screen: screen, order: 400, header: { RGAppStrings.CameraMasks.Round.Section.camera }, footer: { _ in RGAppStrings.CameraMasks.Round.cameraFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGCameraMasksMenu.sectionRecording, screen: screen, order: 500, header: { RGAppStrings.CameraMasks.Round.Section.recording }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGCameraMasksMenu.sectionSound, screen: screen, order: 600, header: { RGAppStrings.CameraMasks.Round.Section.sound }, footer: { _ in RGAppStrings.CameraMasks.Round.soundFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGCameraMasksMenu.sectionWatermark, screen: screen, order: 700, header: { RGAppStrings.CameraMasks.Round.Section.watermark }, footer: { _ in RGAppStrings.CameraMasks.Round.watermarkFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGCameraMasksMenu.sectionGallery, screen: screen, order: 800, header: { RGAppStrings.CameraMasks.Round.Section.gallery }, footer: { _ in RGAppStrings.CameraMasks.Round.galleryFooter }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGCameraMasksMenu.sectionPhotoWatermark, screen: screen, order: 900, header: { RGAppStrings.CameraMasks.Photo.section }, footer: { _ in RGAppStrings.CameraMasks.Photo.footer }))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGCameraMasksMenu.sectionReset, screen: screen, order: 1000))
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(id: RGCameraMasksMenu.sectionCalls, screen: .tab(.mediaCalls), order: 800, header: { RGAppStrings.CameraMasks.Calls.section }, footer: { _ in RGAppStrings.CameraMasks.Calls.footer }))
    }

    private static func registerPreview() {
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.roundVideo.preview",
            section: .preview(of: RGCameraMasksMenu.tab),
            order: 100,
            title: { "" },
            kind: .preview(.custom(height: 236.0, make: { _ in
                return RGRoundVideoPreviewView(frame: .zero)
            }))
        ))
    }

    // MARK: Masks

    private static func registerMasks() {
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.masks.enabled",
            section: .main(of: RGCameraMasksMenu.tab),
            order: 100,
            title: { RGAppStrings.CameraMasks.Masks.enabled },
            subtitle: { RGAppStrings.CameraMasks.Masks.enabledInfo },
            kind: .toggle(.global(RGMaskSettings.enabled)),
            searchKeywords: { [RGAppStrings.CameraMasks.Masks.keywords] }
        ))
        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(
                id: RGCameraMasksMenu.masksTab,
                parent: .tab(RGCameraMasksMenu.tab),
                title: { RGAppStrings.CameraMasks.Masks.title },
                makeScreen: { context in
                    return rgMakeMaskLibraryScreen(context: context.context, target: .current)
                },
                searchKeywords: { [RGAppStrings.CameraMasks.Masks.keywords] }
            ),
            linkIn: .main(of: RGCameraMasksMenu.tab),
            order: 200,
            subtitle: { RGAppStrings.CameraMasks.Masks.chooseInfo },
            icon: .system("theatermasks"),
            label: { context in
                return RGMaskEngine.title(RGMaskSelection(storage: RGMaskSettings.selection.value))
            }
        )
        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(
                id: RGCameraMasksMenu.studioTab,
                parent: .tab(RGCameraMasksMenu.tab),
                title: { RGAppStrings.CameraMasks.Studio.title },
                makeScreen: { context in
                    return rgMakeMaskStudioHome(context: context.context)
                },
                searchKeywords: { [RGAppStrings.CameraMasks.Studio.keywords] }
            ),
            linkIn: .main(of: RGCameraMasksMenu.tab),
            order: 300,
            subtitle: { RGAppStrings.CameraMasks.Studio.info },
            icon: .system("paintbrush"),
            label: { _ in
                let count = RGMaskStore.shared.currentEntries.count
                return count > 0 ? "\(count)" : nil
            }
        )
    }

    // MARK: Quality

    private static func registerQuality() {
        let section = RGCameraMasksMenu.sectionQuality
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.roundVideo.resolution",
            section: section,
            order: 100,
            title: { RGAppStrings.CameraMasks.Round.resolution },
            kind: .choice(.global(RGRoundVideoSettings.resolution), options: [
                RGMenuChoiceOption(value: "standard", title: { RGAppStrings.CameraMasks.Round.asTelegram }),
                RGMenuChoiceOption(value: "400", title: { RGAppStrings.CameraMasks.Round.side(side: "400") }),
                RGMenuChoiceOption(value: "512", title: { RGAppStrings.CameraMasks.Round.side(side: "512") }),
                RGMenuChoiceOption(value: "640", title: { RGAppStrings.CameraMasks.Round.side(side: "640") })
            ]),
            searchKeywords: { [RGAppStrings.CameraMasks.Round.qualityKeywords] }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.roundVideo.bitrate",
            section: section,
            order: 200,
            title: { RGAppStrings.CameraMasks.Round.bitrate },
            kind: .slider(.global(RGRoundVideoSettings.bitrate), range: 0.0 ... 4000.0, step: 500.0, format: { value in
                if value < 500.0 {
                    return RGAppStrings.CameraMasks.Round.asTelegram
                }
                // What is really recorded: above Telegram's size limit the bitrate is lowered
                // (RGRoundVideoConfig.recording), so the slider says so instead of the chosen value.
                if let maximum = RGRoundVideoServerLimits.maximumVideoKbps(audioKbps: RGRoundVideoServerLimits.audioKbps), Double(maximum) < min(4000.0, value) {
                    return RGAppStrings.CameraMasks.Round.bitrateLimited(value: String(format: "%.1f", Double(maximum) / 1000.0))
                }
                return RGAppStrings.CameraMasks.Round.bitrateValue(value: String(format: "%.1f", value / 1000.0))
            })
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.roundVideo.codec",
            section: section,
            order: 300,
            title: { RGAppStrings.CameraMasks.Round.codec },
            kind: .choice(.global(RGRoundVideoSettings.codec), options: [
                RGMenuChoiceOption(value: RGRoundVideoCodec.h264.rawValue, title: { RGAppStrings.CameraMasks.Round.codecH264 }),
                RGMenuChoiceOption(value: RGRoundVideoCodec.hevc.rawValue, title: { RGAppStrings.CameraMasks.Round.codecHevc })
            ])
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.roundVideo.frameRate",
            section: section,
            order: 400,
            title: { RGAppStrings.CameraMasks.Round.frameRate },
            subtitle: { RGAppStrings.CameraMasks.Round.frameRateInfo },
            kind: .choice(.global(RGRoundVideoSettings.frameRate), options: [
                RGMenuChoiceOption(value: "30", title: { RGAppStrings.CameraMasks.Round.fps(fps: "30") }),
                RGMenuChoiceOption(value: "60", title: { RGAppStrings.CameraMasks.Round.fps(fps: "60") })
            ])
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.roundVideo.stabilization",
            section: section,
            order: 500,
            title: { RGAppStrings.CameraMasks.Round.stabilization },
            kind: .choice(.global(RGRoundVideoSettings.stabilization), options: [
                RGMenuChoiceOption(value: RGRoundVideoStabilization.standard.rawValue, title: { RGAppStrings.CameraMasks.Round.stabilizationStandard }),
                RGMenuChoiceOption(value: RGRoundVideoStabilization.off.rawValue, title: { RGAppStrings.CameraMasks.Round.stabilizationOff }),
                RGMenuChoiceOption(value: RGRoundVideoStabilization.cinematic.rawValue, title: { RGAppStrings.CameraMasks.Round.stabilizationCinematic })
            ])
        ))
    }

    // MARK: Camera

    private static func registerCamera() {
        let section = RGCameraMasksMenu.sectionCamera
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.roundVideo.rearCamera",
            section: section,
            order: 100,
            title: { RGAppStrings.CameraMasks.Round.rearCamera },
            subtitle: { RGAppStrings.CameraMasks.Round.rearCameraInfo },
            kind: .toggle(.global(RGRoundVideoSettings.startWithRearCamera))
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.roundVideo.startZoom",
            section: section,
            order: 200,
            title: { RGAppStrings.CameraMasks.Round.startZoom },
            kind: .choice(.global(RGRoundVideoSettings.startZoom), options: [
                RGMenuChoiceOption(value: RGRoundVideoStartZoom.one.rawValue, title: { RGAppStrings.CameraMasks.Round.zoomOne }),
                RGMenuChoiceOption(value: RGRoundVideoStartZoom.two.rawValue, title: { RGAppStrings.CameraMasks.Round.zoomTwo }),
                RGMenuChoiceOption(value: RGRoundVideoStartZoom.last.rawValue, title: { RGAppStrings.CameraMasks.Round.zoomLast })
            ])
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.roundVideo.rememberZoom",
            section: section,
            order: 300,
            title: { RGAppStrings.CameraMasks.Round.rememberZoom },
            subtitle: { RGAppStrings.CameraMasks.Round.rememberZoomInfo },
            kind: .toggle(.global(RGRoundVideoSettings.rememberZoom))
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.roundVideo.zoomSlider",
            section: section,
            order: 400,
            title: { RGAppStrings.CameraMasks.Round.zoomSlider },
            subtitle: { RGAppStrings.CameraMasks.Round.zoomSliderInfo },
            kind: .toggle(.global(RGRoundVideoSettings.zoomSlider))
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.roundVideo.rearHalfZoom",
            section: section,
            order: 450,
            title: { RGAppStrings.CameraMasks.Round.rearHalfZoom },
            subtitle: { RGAppStrings.CameraMasks.Round.rearHalfZoomInfo },
            kind: .toggle(.global(RGRoundVideoSettings.rearHalfZoom)),
            isVisible: { _ in RGRoundVideoConfig.hasUltraWideCamera }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.roundVideo.flipAnimation",
            section: section,
            order: 500,
            title: { RGAppStrings.CameraMasks.Round.flipAnimation },
            subtitle: { RGAppStrings.CameraMasks.Round.flipAnimationInfo },
            kind: .toggle(.global(RGRoundVideoSettings.flipAnimation))
        ))
    }

    // MARK: Recording

    private static func registerRecording() {
        let section = RGCameraMasksMenu.sectionRecording
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.roundVideo.countdown", section: section, order: 100, title: { RGAppStrings.CameraMasks.Round.countdown }, subtitle: { RGAppStrings.CameraMasks.Round.countdownInfo }, kind: .toggle(.global(RGRoundVideoSettings.countdown))))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.roundVideo.viewOnce", section: section, order: 200, title: { RGAppStrings.CameraMasks.Round.viewOnce }, subtitle: { RGAppStrings.CameraMasks.Round.viewOnceInfo }, kind: .toggle(.global(RGRoundVideoSettings.viewOnceByDefault))))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.roundVideo.sendAsVideo", section: section, order: 300, title: { RGAppStrings.CameraMasks.Round.sendAsVideo }, subtitle: { RGAppStrings.CameraMasks.Round.sendAsVideoInfo }, kind: .toggle(.global(RGRoundVideoSettings.sendAsRegularVideo))))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.roundVideo.saveToGallery", section: section, order: 400, title: { RGAppStrings.CameraMasks.Round.saveToGallery }, subtitle: { RGAppStrings.CameraMasks.Round.saveToGalleryInfo }, kind: .toggle(.global(RGRoundVideoSettings.saveCopyToGallery))))
    }

    // MARK: Sound

    private static func registerSound() {
        let section = RGCameraMasksMenu.sectionSound
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.roundVideo.microphone",
            section: section,
            order: 100,
            title: { RGAppStrings.CameraMasks.Round.microphone },
            kind: .choice(.global(RGRoundVideoSettings.microphoneMode), options: [
                RGMenuChoiceOption(value: RGRoundVideoMicrophoneMode.standard.rawValue, title: { RGAppStrings.CameraMasks.Round.asTelegram }),
                RGMenuChoiceOption(value: RGRoundVideoMicrophoneMode.videoRecording.rawValue, title: { RGAppStrings.CameraMasks.Round.microphoneVideo }),
                RGMenuChoiceOption(value: RGRoundVideoMicrophoneMode.voiceChat.rawValue, title: { RGAppStrings.CameraMasks.Round.microphoneVoice })
            ])
        ))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.roundVideo.normalize", section: section, order: 200, title: { RGAppStrings.CameraMasks.Round.normalize }, subtitle: { RGAppStrings.CameraMasks.Round.normalizeInfo }, kind: .toggle(.global(RGRoundVideoSettings.normalizeAudio))))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.roundVideo.mute", section: section, order: 300, title: { RGAppStrings.CameraMasks.Round.mute }, subtitle: { RGAppStrings.CameraMasks.Round.muteInfo }, kind: .toggle(.global(RGRoundVideoSettings.muteAudio))))
    }

    // MARK: Watermark (round)

    static func fontOptions() -> [RGMenuChoiceOption] {
        return [
            RGMenuChoiceOption(value: RGWatermarkFont.regular.rawValue, title: { RGAppStrings.CameraMasks.Watermark.fontRegular }),
            RGMenuChoiceOption(value: RGWatermarkFont.bold.rawValue, title: { RGAppStrings.CameraMasks.Watermark.fontBold }),
            RGMenuChoiceOption(value: RGWatermarkFont.mono.rawValue, title: { RGAppStrings.CameraMasks.Watermark.fontMono }),
            RGMenuChoiceOption(value: RGWatermarkFont.italic.rawValue, title: { RGAppStrings.CameraMasks.Watermark.fontItalic })
        ]
    }

    static func colorOptions() -> [RGMenuChoiceOption] {
        return [
            RGMenuChoiceOption(value: RGWatermarkColor.white.rawValue, title: { RGAppStrings.CameraMasks.Watermark.colorWhite }),
            RGMenuChoiceOption(value: RGWatermarkColor.black.rawValue, title: { RGAppStrings.CameraMasks.Watermark.colorBlack }),
            RGMenuChoiceOption(value: RGWatermarkColor.red.rawValue, title: { RGAppStrings.CameraMasks.Watermark.colorRed }),
            RGMenuChoiceOption(value: RGWatermarkColor.yellow.rawValue, title: { RGAppStrings.CameraMasks.Watermark.colorYellow })
        ]
    }

    /// A row that edits a text setting in a prompt.
    static func textRow(id: String, section: RGMenuSectionID, order: Int, title: @escaping () -> String, prompt: @escaping () -> String, setting: RGSetting<String>, limit: Int, isVisible: ((RGMenuContext) -> Bool)?) -> RGMenuRow {
        return RGMenuRow(
            id: id,
            section: section,
            order: order,
            title: title,
            kind: .action({ context in
                context.present(promptController(context: context.context, text: prompt(), value: setting.value, placeholder: RGAppStrings.CameraMasks.Watermark.placeholder, characterLimit: limit, apply: { value in
                    if let value {
                        setting.set(value.trimmingCharacters(in: .whitespacesAndNewlines))
                    }
                }))
            }),
            isVisible: isVisible,
            label: { _ in
                let value = setting.value
                return value.isEmpty ? RGAppStrings.CameraMasks.Watermark.noText : value
            }
        )
    }

    private static func registerWatermark() {
        let section = RGCameraMasksMenu.sectionWatermark
        let isOn: (RGMenuContext) -> Bool = { _ in
            return RGRoundVideoSettings.watermark.value
        }
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.roundVideo.watermark", section: section, order: 100, title: { RGAppStrings.CameraMasks.Round.watermark }, kind: .toggle(.global(RGRoundVideoSettings.watermark)), searchKeywords: { [RGAppStrings.CameraMasks.Watermark.keywords] }))
        RGMenuRegistry.register(RGCameraMasksMenu.textRow(id: "cameraMasks.roundVideo.watermarkText", section: section, order: 200, title: { RGAppStrings.CameraMasks.Watermark.text }, prompt: { RGAppStrings.CameraMasks.Watermark.textPrompt }, setting: RGRoundVideoSettings.watermarkText, limit: 48, isVisible: isOn))
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.roundVideo.watermarkPosition",
            section: section,
            order: 300,
            title: { RGAppStrings.CameraMasks.Watermark.position },
            kind: .choice(.global(RGRoundVideoSettings.watermarkPosition), options: [
                RGMenuChoiceOption(value: RGRoundWatermarkPosition.bottom.rawValue, title: { RGAppStrings.CameraMasks.Watermark.positionBottom }),
                RGMenuChoiceOption(value: RGRoundWatermarkPosition.top.rawValue, title: { RGAppStrings.CameraMasks.Watermark.positionTop }),
                RGMenuChoiceOption(value: RGRoundWatermarkPosition.center.rawValue, title: { RGAppStrings.CameraMasks.Watermark.positionCenter })
            ]),
            isVisible: isOn
        ))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.roundVideo.watermarkFont", section: section, order: 400, title: { RGAppStrings.CameraMasks.Watermark.font }, kind: .choice(.global(RGRoundVideoSettings.watermarkFont), options: RGCameraMasksMenu.fontOptions()), isVisible: isOn))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.roundVideo.watermarkSize", section: section, order: 500, title: { RGAppStrings.CameraMasks.Watermark.size }, kind: .slider(.global(RGRoundVideoSettings.watermarkSize), range: 2.0 ... 12.0, step: 1.0, format: { value in RGAppStrings.CameraMasks.Watermark.percent(value: "\(Int(value))") }), isVisible: isOn))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.roundVideo.watermarkOpacity", section: section, order: 600, title: { RGAppStrings.CameraMasks.Watermark.opacity }, kind: .slider(.global(RGRoundVideoSettings.watermarkOpacity), range: 10.0 ... 100.0, step: 5.0, format: { value in RGAppStrings.CameraMasks.Watermark.percent(value: "\(Int(value))") }), isVisible: isOn))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.roundVideo.watermarkColor", section: section, order: 700, title: { RGAppStrings.CameraMasks.Watermark.color }, kind: .choice(.global(RGRoundVideoSettings.watermarkColor), options: RGCameraMasksMenu.colorOptions()), isVisible: isOn))
    }

    // MARK: Gallery (video → round, SG-F5)

    private static func registerGallery() {
        let section = RGCameraMasksMenu.sectionGallery
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.roundVideo.galleryAsRound", section: section, order: 100, title: { RGAppStrings.CameraMasks.Round.galleryAsRound }, subtitle: { RGAppStrings.CameraMasks.Round.galleryAsRoundInfo }, kind: .toggle(.global(RGRoundVideoSettings.galleryVideosAsRound))))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.roundVideo.galleryMenuItem", section: section, order: 150, title: { RGAppStrings.CameraMasks.Round.galleryMenuItem }, subtitle: { RGAppStrings.CameraMasks.Round.galleryMenuItemInfo }, kind: .toggle(.global(RGRoundVideoSettings.galleryMenuItem)), isVisible: { _ in !RGRoundVideoSettings.galleryVideosAsRound.value }))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.gallery.hideCamera", section: section, order: 200, title: { RGAppStrings.CameraMasks.Gallery.hideCamera }, subtitle: { RGAppStrings.CameraMasks.Gallery.hideCameraInfo }, kind: .toggle(.global(RGGalleryCameraSettings.hideCamera))))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.gallery.noLivePreview", section: section, order: 300, title: { RGAppStrings.CameraMasks.Gallery.noLivePreview }, subtitle: { RGAppStrings.CameraMasks.Gallery.noLivePreviewInfo }, kind: .toggle(.global(RGGalleryCameraSettings.noLivePreview)), isVisible: { _ in !RGGalleryCameraSettings.hideCamera.value }))
    }

    // MARK: Photo watermark

    private static func registerPhotoWatermark() {
        let section = RGCameraMasksMenu.sectionPhotoWatermark
        let isOn: (RGMenuContext) -> Bool = { _ in
            return RGPhotoWatermarkSettings.enabled.value
        }
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.photoWatermark.preview", section: section, order: 50, title: { "" }, kind: .preview(.custom(height: 190.0, make: { _ in RGPhotoWatermarkPreviewView(frame: .zero) }))))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.photoWatermark.enabled", section: section, order: 100, title: { RGAppStrings.CameraMasks.Photo.enabled }, subtitle: { RGAppStrings.CameraMasks.Photo.enabledInfo }, kind: .toggle(.global(RGPhotoWatermarkSettings.enabled)), searchKeywords: { [RGAppStrings.CameraMasks.Watermark.keywords] }))
        RGMenuRegistry.register(RGCameraMasksMenu.textRow(id: "cameraMasks.photoWatermark.text", section: section, order: 200, title: { RGAppStrings.CameraMasks.Watermark.text }, prompt: { RGAppStrings.CameraMasks.Watermark.textPrompt }, setting: RGPhotoWatermarkSettings.text, limit: 40, isVisible: isOn))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.photoWatermark.tiled", section: section, order: 300, title: { RGAppStrings.CameraMasks.Photo.tiled }, kind: .toggle(.global(RGPhotoWatermarkSettings.tiled)), isVisible: isOn))
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.photoWatermark.position",
            section: section,
            order: 400,
            title: { RGAppStrings.CameraMasks.Watermark.position },
            kind: .choice(.global(RGPhotoWatermarkSettings.position), options: [
                RGMenuChoiceOption(value: RGPhotoWatermarkPosition.bottomRight.rawValue, title: { RGAppStrings.CameraMasks.Photo.bottomRight }),
                RGMenuChoiceOption(value: RGPhotoWatermarkPosition.bottomLeft.rawValue, title: { RGAppStrings.CameraMasks.Photo.bottomLeft }),
                RGMenuChoiceOption(value: RGPhotoWatermarkPosition.topRight.rawValue, title: { RGAppStrings.CameraMasks.Photo.topRight }),
                RGMenuChoiceOption(value: RGPhotoWatermarkPosition.topLeft.rawValue, title: { RGAppStrings.CameraMasks.Photo.topLeft }),
                RGMenuChoiceOption(value: RGPhotoWatermarkPosition.center.rawValue, title: { RGAppStrings.CameraMasks.Watermark.positionCenter })
            ]),
            isVisible: { context in isOn(context) && !RGPhotoWatermarkSettings.tiled.value }
        ))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.photoWatermark.font", section: section, order: 500, title: { RGAppStrings.CameraMasks.Watermark.font }, kind: .choice(.global(RGPhotoWatermarkSettings.font), options: RGCameraMasksMenu.fontOptions()), isVisible: isOn))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.photoWatermark.size", section: section, order: 600, title: { RGAppStrings.CameraMasks.Watermark.size }, kind: .slider(.global(RGPhotoWatermarkSettings.size), range: 2.0 ... 12.0, step: 1.0, format: { value in RGAppStrings.CameraMasks.Watermark.percent(value: "\(Int(value))") }), isVisible: isOn))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.photoWatermark.opacity", section: section, order: 700, title: { RGAppStrings.CameraMasks.Watermark.opacity }, kind: .slider(.global(RGPhotoWatermarkSettings.opacity), range: 10.0 ... 100.0, step: 5.0, format: { value in RGAppStrings.CameraMasks.Watermark.percent(value: "\(Int(value))") }), isVisible: isOn))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.photoWatermark.color", section: section, order: 800, title: { RGAppStrings.CameraMasks.Watermark.color }, kind: .choice(.global(RGPhotoWatermarkSettings.color), options: RGCameraMasksMenu.colorOptions()), isVisible: isOn))
    }

    // MARK: Reset

    private static func registerReset() {
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.roundVideo.reset",
            section: RGCameraMasksMenu.sectionReset,
            order: 100,
            title: { RGAppStrings.CameraMasks.Round.reset },
            kind: .action({ context in
                let presentationData = context.presentationData
                context.present(textAlertController(context: context.context, title: RGAppStrings.CameraMasks.Round.resetTitle, text: RGAppStrings.CameraMasks.Round.resetText, actions: [
                    TextAlertAction(type: .genericAction, title: presentationData.strings.Common_Cancel, action: {}),
                    TextAlertAction(type: .destructiveAction, title: RGAppStrings.CameraMasks.Round.resetConfirm, action: {
                        for setting in RGRoundVideoSettings.resettableKeys {
                            setting.reset()
                        }
                    })
                ]))
            }),
            isEnabled: { _ in
                return RGRoundVideoSettings.resettableKeys.contains(where: { !$0.isDefault() })
            },
            isDestructive: true
        ))
    }

    // MARK: Calls

    private static func registerCalls() {
        let section = RGCameraMasksMenu.sectionCalls
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.calls.masks", section: section, order: 100, title: { RGAppStrings.CameraMasks.Calls.masks }, subtitle: { RGAppStrings.CameraMasks.Calls.masksInfo }, kind: .toggle(.global(RGMaskSettings.inCalls)), searchKeywords: { [RGAppStrings.CameraMasks.Masks.keywords] }))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.virtualCamera.enabled", section: section, order: 200, title: { RGAppStrings.CameraMasks.VirtualCamera.enabled }, subtitle: { RGAppStrings.CameraMasks.VirtualCamera.enabledInfo }, kind: .toggle(.global(RGVirtualCameraSettings.enabled)), searchKeywords: { [RGAppStrings.CameraMasks.VirtualCamera.keywords] }))
        RGMenuRegistry.register(RGMenuRow(id: "cameraMasks.virtualCamera.loop", section: section, order: 300, title: { RGAppStrings.CameraMasks.VirtualCamera.loop }, kind: .toggle(.global(RGVirtualCameraSettings.loop)), isVisible: { _ in RGVirtualCameraSettings.enabled.value }))
        RGMenuRegistry.register(
            tab: RGMenuTabDescriptor(
                id: RGCameraMasksMenu.virtualCameraTab,
                parent: .tab(.mediaCalls),
                title: { RGAppStrings.CameraMasks.VirtualCamera.library },
                makeScreen: { context in
                    return rgMakeVirtualCameraScreen(context: context.context)
                },
                searchKeywords: { [RGAppStrings.CameraMasks.VirtualCamera.keywords] }
            ),
            linkIn: RGCameraMasksMenu.sectionCalls,
            order: 400,
            subtitle: { RGAppStrings.CameraMasks.VirtualCamera.libraryInfo },
            icon: .system("photo.on.rectangle"),
            label: { _ in
                if let item = RGVirtualCameraSettings.selectedItem {
                    return item.title
                }
                return nil
            }
        )
    }

    // MARK: Anonymous mode

    private static func registerAnonymousMode() {
        let tab = RGMenuTabID.privacyAnonymousMode
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.anonymous.active",
            section: .main(of: tab),
            order: 100,
            title: { RGAppStrings.CameraMasks.Anonymous.toggle },
            subtitle: { RGAppStrings.CameraMasks.Anonymous.toggleInfo },
            kind: .toggle(.account(RGAnonymousMode.isActive)),
            searchKeywords: { [RGAppStrings.CameraMasks.Anonymous.keywords] }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.anonymous.mask",
            section: .main(of: tab),
            order: 200,
            title: { RGAppStrings.CameraMasks.Anonymous.mask },
            kind: .action({ context in
                context.push(rgMakeMaskLibraryScreen(context: context.context, target: .anonymous))
            }),
            label: { _ in
                return RGMaskEngine.title(RGMaskSelection(storage: RGAnonymousMode.mask.value))
            }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "cameraMasks.anonymous.voice",
            section: .main(of: tab),
            order: 300,
            title: { RGAppStrings.CameraMasks.Anonymous.voice },
            kind: .action({ context in
                let presets = RGAnonymousMode.allVoicePresets()
                let sheet = UIAlertController(title: RGAppStrings.CameraMasks.Anonymous.voice, message: nil, preferredStyle: .actionSheet)
                for preset in presets {
                    let title = (preset.id == RGAnonymousMode.voice.value ? "✓ " : "") + preset.title()
                    sheet.addAction(UIAlertAction(title: title, style: .default, handler: { _ in
                        RGAnonymousMode.voice.set(preset.id)
                    }))
                }
                sheet.addAction(UIAlertAction(title: context.presentationData.strings.Common_Cancel, style: .cancel))
                context.presentNative(sheet)
            }),
            isVisible: { _ in
                return !RGAnonymousMode.voicePresets.isEmpty
            },
            label: { _ in
                let value = RGAnonymousMode.voice.value
                return RGAnonymousMode.allVoicePresets().first(where: { $0.id == value })?.title()
            }
        ))
    }
}

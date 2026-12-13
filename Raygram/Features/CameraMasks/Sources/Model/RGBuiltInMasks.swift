import Foundation
import RGCore

/// The masks that ship with the app. They are ordinary manifests rendered by the same engine as
/// catalog and own masks (one code path), and they never touch the disk or the network.
enum RGBuiltInMasks {
    static let ids: [String] = [
        "autoBlur", "pixelate", "heavyFaceBlur", "backgroundBlur",
        "colorNoir", "sepiaVintage", "chrome", "fade", "warmTone", "coldTone",
        "emojiFire", "emojiSkull", "emojiRay", "emojiAlien", "emojiClown", "emojiRobot", "emojiCool"
    ]

    static func manifest(id: String) -> RGMaskManifest? {
        let effects: [RGMaskEffect]
        switch id {
        case "autoBlur":
            effects = [RGMaskEffect.filter("blur.gaussianFace", params: ["radius": .number(28.0)])]
        case "heavyFaceBlur":
            effects = [RGMaskEffect.filter("blur.gaussianFace", params: ["radius": .number(45.0)])]
        case "pixelate":
            effects = [RGMaskEffect.filter("blur.pixelFace", params: ["scale": .number(24.0)])]
        case "backgroundBlur":
            effects = [RGMaskEffect.filter("blur.background", params: ["radius": .number(18.0)])]
        case "colorNoir":
            effects = [RGMaskEffect(type: .colorFilter, preset: .noir)]
        case "sepiaVintage":
            effects = [RGMaskEffect(type: .colorFilter, preset: .sepia)]
        case "chrome":
            effects = [RGMaskEffect(type: .colorFilter, preset: .chrome)]
        case "fade":
            effects = [RGMaskEffect(type: .colorFilter, preset: .fade)]
        case "warmTone":
            effects = [RGMaskEffect(type: .colorFilter, preset: .warm)]
        case "coldTone":
            effects = [RGMaskEffect(type: .colorFilter, preset: .cold)]
        default:
            guard let emoji = RGBuiltInMasks.emoji(id: id) else {
                return nil
            }
            effects = [RGMaskEffect(type: .emojiHead, emoji: emoji)]
        }
        return RGMaskManifest(id: id, name: [:], effects: effects)
    }

    /// Glyph of the mask's chip.
    static func glyph(id: String) -> String {
        if let emoji = RGBuiltInMasks.emoji(id: id) {
            return emoji
        }
        switch id {
        case "autoBlur", "heavyFaceBlur":
            return "🌫"
        case "pixelate":
            return "🟪"
        case "backgroundBlur":
            return "🧍"
        case "colorNoir":
            return "⚫️"
        case "sepiaVintage":
            return "🟤"
        case "chrome":
            return "💿"
        case "fade":
            return "🌁"
        case "warmTone":
            return "🌅"
        case "coldTone":
            return "🧊"
        default:
            return "🎭"
        }
    }

    private static func emoji(id: String) -> String? {
        switch id {
        case "emojiFire":
            return "🔥"
        case "emojiSkull":
            return "💀"
        case "emojiRay":
            return "👻"
        case "emojiAlien":
            return "👽"
        case "emojiClown":
            return "🤡"
        case "emojiRobot":
            return "🤖"
        case "emojiCool":
            return "😎"
        default:
            return nil
        }
    }

    static func title(id: String) -> String {
        switch id {
        case "autoBlur":
            return RGAppStrings.CameraMasks.BuiltIn.autoBlur
        case "heavyFaceBlur":
            return RGAppStrings.CameraMasks.BuiltIn.heavyFaceBlur
        case "pixelate":
            return RGAppStrings.CameraMasks.BuiltIn.pixelate
        case "backgroundBlur":
            return RGAppStrings.CameraMasks.BuiltIn.backgroundBlur
        case "colorNoir":
            return RGAppStrings.CameraMasks.BuiltIn.colorNoir
        case "sepiaVintage":
            return RGAppStrings.CameraMasks.BuiltIn.sepiaVintage
        case "chrome":
            return RGAppStrings.CameraMasks.BuiltIn.chrome
        case "fade":
            return RGAppStrings.CameraMasks.BuiltIn.fade
        case "warmTone":
            return RGAppStrings.CameraMasks.BuiltIn.warmTone
        case "coldTone":
            return RGAppStrings.CameraMasks.BuiltIn.coldTone
        case "emojiFire":
            return RGAppStrings.CameraMasks.BuiltIn.emojiFire
        case "emojiSkull":
            return RGAppStrings.CameraMasks.BuiltIn.emojiSkull
        case "emojiRay":
            return RGAppStrings.CameraMasks.BuiltIn.emojiRay
        case "emojiAlien":
            return RGAppStrings.CameraMasks.BuiltIn.emojiAlien
        case "emojiClown":
            return RGAppStrings.CameraMasks.BuiltIn.emojiClown
        case "emojiRobot":
            return RGAppStrings.CameraMasks.BuiltIn.emojiRobot
        case "emojiCool":
            return RGAppStrings.CameraMasks.BuiltIn.emojiCool
        default:
            return id
        }
    }
}

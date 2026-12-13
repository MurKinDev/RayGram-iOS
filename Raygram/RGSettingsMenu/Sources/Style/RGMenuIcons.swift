import Foundation
import UIKit
import Display
import AppBundle
import TelegramPresentationData

// Owner's decision (2026-10-21): line template glyphs, 24 pt in a 26 pt zone, no tiles, no glow,
// brightness 83 % on the mock-up scale. Every menu glyph is tinted by this one function.
public func rgMenuIconColor(theme: PresentationTheme) -> UIColor {
    if theme.overallDarkAppearance {
        return UIColor(rgb: 0xE3E3E8)
    } else {
        return UIColor(rgb: 0xB6B6BD)
    }
}

/// The menu's brand glyph: the app's plane («Item List/Icons/Raygram», a template PDF), tinted
/// like every other row icon. The old ray pictures of this catalog stay unused for now.
let rgRayGlyphName = "Item List/Icons/Raygram"

/// Side of the root header's ray.
let rgSettingsHeaderMarkSide: CGFloat = 64.0

private let rgMenuIconSize = CGSize(width: 24.0, height: 24.0)

/// Main-thread cache: menu screens are rebuilt on every settings change, and a fresh UIImage per
/// rebuild would make ItemList re-apply every icon (it compares images by identity).
private final class RGMenuIconCache {
    static let shared = RGMenuIconCache()

    private var images: [String: UIImage] = [:]
    // The tile is asked for by Telegram's Settings, which may build its rows off the main thread:
    // static lets are initialized once and thread-safely.
    private static let tile: UIImage? = rgRenderSettingsTile()

    func image(for icon: RGMenuIcon, color: UIColor) -> UIImage? {
        assert(Thread.isMainThread)
        let key = "\(icon)|\(color.rgHexKey)"
        if let image = self.images[key] {
            return image
        }
        guard let image = rgRenderMenuIcon(icon, color: color) else {
            return nil
        }
        self.images[key] = image
        return image
    }

    func settingsTile() -> UIImage? {
        return RGMenuIconCache.tile
    }

    func mark(color: UIColor) -> UIImage? {
        assert(Thread.isMainThread)
        let key = "headerMark|\(color.rgHexKey)"
        if let image = self.images[key] {
            return image
        }
        guard let image = rgRenderHeaderMark(color: color) else {
            return nil
        }
        self.images[key] = image
        return image
    }
}

private extension UIColor {
    var rgHexKey: String {
        var red: CGFloat = 0.0
        var green: CGFloat = 0.0
        var blue: CGFloat = 0.0
        var alpha: CGFloat = 0.0
        self.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return String(format: "%02x%02x%02x%02x", Int(red * 255.0), Int(green * 255.0), Int(blue * 255.0), Int(alpha * 255.0))
    }
}

/// Glyph for a menu row, 24 pt, tinted with `rgMenuIconColor(theme:)`.
public func rgMenuIcon(_ icon: RGMenuIcon, theme: PresentationTheme) -> UIImage? {
    return RGMenuIconCache.shared.image(for: icon, color: rgMenuIconColor(theme: theme))
}

/// Same glyph tinted with an arbitrary color (accent marks in previews).
func rgMenuIcon(_ icon: RGMenuIcon, color: UIColor) -> UIImage? {
    return RGMenuIconCache.shared.image(for: icon, color: color)
}

/// The «RayGram» row in Telegram's Settings: the standard 30 pt tile, like its neighbours.
public func rgSettingsTileIcon() -> UIImage? {
    return RGMenuIconCache.shared.settingsTile()
}

/// The mark in the root header: the plain ray (owner, 2026-10-27: no tile, gradient or corners),
/// 64 pt, in the theme's primary text color so it reads on light and dark backgrounds.
func rgSettingsHeaderMark(theme: PresentationTheme) -> UIImage? {
    return RGMenuIconCache.shared.mark(color: theme.list.itemPrimaryTextColor)
}

private let rgBrandColors: [UIColor] = [UIColor(rgb: 0x5B5B66), UIColor(rgb: 0x1F1F24)]

private func rgRenderMenuIcon(_ icon: RGMenuIcon, color: UIColor) -> UIImage? {
    let tinted: UIImage?
    switch icon {
    case let .bundle(name):
        tinted = generateTintedImage(image: UIImage(bundleImageName: name), color: color)
    case let .system(name):
        let configuration = UIImage.SymbolConfiguration(pointSize: 18.0, weight: .regular)
        tinted = UIImage(systemName: name, withConfiguration: configuration)?.withTintColor(color, renderingMode: .alwaysOriginal)
    case .ray:
        if let image = UIImage(bundleImageName: rgRayGlyphName) {
            tinted = generateTintedImage(image: image, color: color)
        } else {
            tinted = rgVectorRay(size: rgMenuIconSize, color: color)
        }
    }
    guard let tinted else {
        return nil
    }
    if tinted.size == rgMenuIconSize {
        return tinted
    }
    // Aspect-fit into the 24 pt canvas so every row's glyph sits on the same grid.
    let scale = min(rgMenuIconSize.width / max(1.0, tinted.size.width), rgMenuIconSize.height / max(1.0, tinted.size.height), 1.0)
    let fittedSize = CGSize(width: floor(tinted.size.width * scale), height: floor(tinted.size.height * scale))
    let renderer = UIGraphicsImageRenderer(size: rgMenuIconSize)
    return renderer.image { _ in
        tinted.draw(in: CGRect(origin: CGPoint(x: floor((rgMenuIconSize.width - fittedSize.width) / 2.0), y: floor((rgMenuIconSize.height - fittedSize.height) / 2.0)), size: fittedSize))
    }
}

private func rgRenderHeaderMark(color: UIColor) -> UIImage? {
    let side = rgSettingsHeaderMarkSide
    if let image = UIImage(bundleImageName: rgRayGlyphName) {
        return generateTintedImage(image: image, color: color)
    }
    // The asset catalog is missing: the row glyph, scaled up (soft, but never a blank header).
    let glyph = UIImage(bundleImageName: rgRayGlyphName).flatMap { generateTintedImage(image: $0, color: color) } ?? rgVectorRay(size: CGSize(width: side, height: side), color: color)
    guard let glyph else {
        return nil
    }
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
    return renderer.image { _ in
        glyph.draw(in: CGRect(x: 0.0, y: 0.0, width: side, height: side))
    }
}

private func rgRenderSettingsTile() -> UIImage? {
    // The app's own settings tile: the plane on black, rendered by Telegram's tile renderer
    // (30 pt, corner radius 8, the same gloss as its neighbours).
    if let image = PresentationResourcesSettings.raygram {
        return image
    }
    return rgRenderBrandMark(size: 30.0, cornerRadius: 8.0, glyphSize: 19.0)
}

private func rgRenderBrandMark(size: CGFloat, cornerRadius: CGFloat, glyphSize: CGFloat) -> UIImage? {
    let glyph = UIImage(bundleImageName: rgRayGlyphName).flatMap { generateTintedImage(image: $0, color: .white) } ?? rgVectorRay(size: CGSize(width: glyphSize, height: glyphSize), color: .white)
    let canvas = CGSize(width: size, height: size)
    let renderer = UIGraphicsImageRenderer(size: canvas)
    return renderer.image { rendererContext in
        let context = rendererContext.cgContext
        let bounds = CGRect(origin: CGPoint(), size: canvas)
        context.addPath(UIBezierPath(roundedRect: bounds, cornerRadius: cornerRadius).cgPath)
        context.clip()

        let colors = rgBrandColors.map(\.cgColor) as CFArray
        var locations: [CGFloat] = [0.0, 1.0]
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: &locations) {
            context.drawLinearGradient(gradient, start: CGPoint(x: 0.0, y: 0.0), end: CGPoint(x: size, y: size), options: [])
        }
        if let glyph {
            let glyphRect = CGRect(x: floor((size - glyphSize) / 2.0), y: floor((size - glyphSize) / 2.0), width: glyphSize, height: glyphSize)
            glyph.draw(in: glyphRect)
        }
    }
}

/// Fallback when the asset catalog of this module is not linked into the app yet: a simple ray
/// (round head, wavy hem, two eyes) so the entry row is never blank.
private func rgVectorRay(size: CGSize, color: UIColor) -> UIImage? {
    let renderer = UIGraphicsImageRenderer(size: size)
    return renderer.image { rendererContext in
        let context = rendererContext.cgContext
        let width = size.width * 0.72
        let height = size.height * 0.84
        let originX = (size.width - width) / 2.0
        let originY = (size.height - height) / 2.0
        let radius = width / 2.0

        let body = UIBezierPath()
        body.move(to: CGPoint(x: originX, y: originY + radius))
        body.addArc(withCenter: CGPoint(x: originX + radius, y: originY + radius), radius: radius, startAngle: CGFloat.pi, endAngle: 0.0, clockwise: true)
        body.addLine(to: CGPoint(x: originX + width, y: originY + height))
        let waves = 3
        let waveWidth = width / CGFloat(waves)
        for i in 0 ..< waves {
            let startX = originX + width - CGFloat(i) * waveWidth
            let endX = startX - waveWidth
            body.addQuadCurve(to: CGPoint(x: endX, y: originY + height), controlPoint: CGPoint(x: (startX + endX) / 2.0, y: originY + height - waveWidth * 0.7))
        }
        body.close()

        let eyeRadius = width * 0.1
        let eyeY = originY + radius * 0.95
        body.append(UIBezierPath(ovalIn: CGRect(x: originX + width * 0.32 - eyeRadius, y: eyeY - eyeRadius, width: eyeRadius * 2.0, height: eyeRadius * 2.4)))
        body.append(UIBezierPath(ovalIn: CGRect(x: originX + width * 0.68 - eyeRadius, y: eyeY - eyeRadius, width: eyeRadius * 2.0, height: eyeRadius * 2.4)))
        body.usesEvenOddFillRule = true

        context.setFillColor(color.cgColor)
        context.addPath(body.cgPath)
        context.fillPath(using: .evenOdd)
    }
}

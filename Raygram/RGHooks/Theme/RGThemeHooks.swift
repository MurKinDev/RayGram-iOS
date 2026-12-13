// Compiled into TelegramPresentationData (filegroup //RayGram/RGHooks:TelegramPresentationDataHookSources).
// One chain of PresentationData transformers instead of edits all over the theme code:
// AMOLED, bubbles, separators, checkmarks… are applied to the PresentationData the app
// publishes. Cells keep reading the theme as upstream does; a change of a feature's appearance
// settings calls `RGThemeHooks.invalidate()` once (on slider release), which re-emits the
// PresentationData and re-lays out the screens — no notification fan-out.

import Foundation
import UIKit
import SwiftSignalKit
import RGCore

public struct RGThemeContext {
    /// The PresentationData for the very first frame (`currentPresentationDataAndSettings`).
    public let isInitial: Bool
}

public enum RGThemeHooks {
    /// Transformer chain over every PresentationData the app publishes. Must be fast and must
    /// return the same object when nothing applies. To force a re-layout while only a
    /// feature's own snapshot changed, return a PresentationData with a new theme instance.
    public static let presentationData = RGHookPoint<(PresentationData, RGThemeContext) -> PresentationData>("theme.presentationData")

    /// Re-emits the app's PresentationData through the chain. Call after a feature's appearance
    /// settings changed (never on every slider tick).
    public static func invalidate() {
        let value = rgThemeRevisionCounter.modify { $0 &+ 1 }
        rgThemeRevisionPromise.set(value)
    }

    /// For screens that replace the app's theme with their own (a chat's theme, a gift theme, a
    /// preview of the other appearance): runs that PresentationData through the chain too. A theme
    /// that already came out of the chain is returned unchanged, so calling it on the app's own
    /// PresentationData is harmless.
    public static func transformSubstitutedPresentationData(_ presentationData: PresentationData) -> PresentationData {
        if RGThemeHooks.presentationData.isEmpty || rgIsChainTheme(presentationData.theme) {
            return presentationData
        }
        return rgTransformPresentationData(presentationData, isInitial: false)
    }
}

/// The shape of a message bubble image (`messageBubbleImage`): radii and which neighbours it
/// merges with (`.extracted` draws no tail).
public struct RGBubbleShape {
    public var maxCornerRadius: CGFloat
    public var minCornerRadius: CGFloat
    public var neighbors: MessageBubbleImageNeighbors
    public let incoming: Bool
    /// nil = upstream (the tail follows `neighbors`); `false` = no tail, the corners stay as the
    /// neighbours make them.
    public var drawsTail: Bool?
    /// nil = upstream (a hairline); otherwise the width of the outline image's stroke, pt (the
    /// bubble editor's «Толщина контура»). Kept within 3 pt: the image leaves 2 pt around
    /// the shape and the stroke is centred on its edge.
    public var outlineWidth: CGFloat? = nil
}

public extension RGThemeHooks {
    /// Transformer of bubble shapes (bubble editor: radii, tails). Images are cached per theme:
    /// after a change call `invalidate()` and return a new theme instance from `presentationData`.
    static let bubbleShape = RGHookPoint<(inout RGBubbleShape) -> Void>("theme.bubbleShape")
}

func rgBubbleShape(maxCornerRadius: CGFloat, minCornerRadius: CGFloat, incoming: Bool, neighbors: MessageBubbleImageNeighbors) -> (CGFloat, CGFloat, MessageBubbleImageNeighbors, Bool?) {
    if RGThemeHooks.bubbleShape.isEmpty {
        return (maxCornerRadius, minCornerRadius, neighbors, nil)
    }
    var shape = RGBubbleShape(maxCornerRadius: maxCornerRadius, minCornerRadius: minCornerRadius, neighbors: neighbors, incoming: incoming, drawsTail: nil)
    for handler in RGThemeHooks.bubbleShape.handlers {
        handler(&shape)
    }
    return (shape.maxCornerRadius, shape.minCornerRadius, shape.neighbors, shape.drawsTail)
}

/// Whether a bubble that has a tail in Telegram (no neighbours below) keeps it. Media bubbles cut
/// their own tail into the image corners (`ImageCorner.Tail`) and ask the same features as the
/// bubble images, so «Без хвостиков» also reaches a photo without a caption.
public func rgBubbleDrawsTail(incoming: Bool) -> Bool {
    if RGThemeHooks.bubbleShape.isEmpty {
        return true
    }
    let (_, _, _, drawsTail) = rgBubbleShape(maxCornerRadius: 16.0, minCornerRadius: 8.0, incoming: incoming, neighbors: .none)
    return drawsTail ?? true
}

/// The stroke width of a bubble's outline image (`messageBubbleImage(…, onlyOutline: true)`); nil —
/// upstream's hairline. Images are cached per theme, so this runs once per image.
func rgBubbleOutlineWidth(incoming: Bool) -> CGFloat? {
    if RGThemeHooks.bubbleShape.isEmpty {
        return nil
    }
    var shape = RGBubbleShape(maxCornerRadius: 16.0, minCornerRadius: 8.0, neighbors: .none, incoming: incoming, drawsTail: nil)
    for handler in RGThemeHooks.bubbleShape.handlers {
        handler(&shape)
    }
    guard let width = shape.outlineWidth else {
        return nil
    }
    return min(3.0, max(0.33, width))
}

private let rgThemeRevisionCounter = Atomic<Int>(value: 0)
private let rgThemeRevisionPromise = ValuePromise<Int>(0, ignoreRepeated: true)

func rgTransformPresentationData(_ presentationData: PresentationData, isInitial: Bool) -> PresentationData {
    if RGThemeHooks.presentationData.isEmpty {
        return presentationData
    }
    let context = RGThemeContext(isInitial: isInitial)
    var result = presentationData
    for handler in RGThemeHooks.presentationData.handlers {
        result = handler(result, context)
    }
    rgNoteChainTheme(result.theme)
    return result
}

// Themes that came out of the chain (held weakly): a screen that substitutes its own theme asks
// the chain only for themes it has not seen, so a theme is never transformed twice.
private final class RGWeakTheme {
    weak var value: PresentationTheme?

    init(_ value: PresentationTheme) {
        self.value = value
    }
}

private let rgChainThemesLock = NSLock()
private var rgChainThemes: [ObjectIdentifier: RGWeakTheme] = [:]

private func rgNoteChainTheme(_ theme: PresentationTheme) {
    rgChainThemesLock.lock()
    if rgChainThemes.count > 64 {
        rgChainThemes = rgChainThemes.filter { $0.value.value != nil }
    }
    rgChainThemes[ObjectIdentifier(theme)] = RGWeakTheme(theme)
    rgChainThemesLock.unlock()
}

private func rgIsChainTheme(_ theme: PresentationTheme) -> Bool {
    rgChainThemesLock.lock()
    defer {
        rgChainThemesLock.unlock()
    }
    return rgChainThemes[ObjectIdentifier(theme)]?.value === theme
}

/// Re-emits `signal`'s latest value on `RGThemeHooks.invalidate()`.
func rgWithThemeRevision<T>(_ signal: Signal<T, NoError>) -> Signal<T, NoError> {
    if RGThemeHooks.presentationData.isEmpty {
        return signal
    }
    return combineLatest(signal, rgThemeRevisionPromise.get())
    |> map { value, _ -> T in
        return value
    }
}

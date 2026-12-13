import Foundation
import Darwin
import os
import SwiftSignalKit
import RGCore

/// Bubble geometry and paint of the bubble editor (nil in the snapshot while the editor is off).
public struct RGBubbleAppearance: Equatable {
    public var incomingRadius: Double
    public var outgoingRadius: Double
    public var padding: Double
    /// 0.4…1, share of the upstream maximum width.
    public var widthFraction: Double
    /// 0…1.
    public var backgroundAlpha: Double
    /// 0…1.
    public var outlineAlpha: Double
    /// pt, 0.5…3.
    public var outlineWidth: Double
    /// nil = the message's text color.
    public var outlineRGB: UInt32?
    /// Liquid-glass bubbles: the bubble's body is a real glass view (`ChatMessageBackground`, 2026-11-09;
    /// OWN1108 drew a translucent fill over a copy of the wallpaper instead).
    public var isGlass: Bool
    /// 0…1: how transparent glass bubbles are (`bubbleGlassTransparency`).
    public var glassTransparency: Double

    /// Whether bubbles get an outline image even on a plain-color background (upstream draws the
    /// outline only over a wallpaper): the editor's outline. Glass has an edge of its own.
    public var drawsOutline: Bool {
        return self.outlineAlpha > 0.0
    }
}

/// Liquid Glass of the bars, buttons and fields (OWN1108). The default is Telegram's look.
public struct RGGlassAppearance: Equatable {
    /// The chosen kind is Telegram's own glass (only meaningful on iOS 26+, where the system's exists).
    /// The app's glass views use the kind of the launch (`RGGlassRuntime`); previews use this one.
    public var usesTelegramGlass = false
    public var followsSystem = true
    /// 0…1; 0.5 = Telegram's own tint, 0 — nearly opaque, 1 — clear.
    public var transparency: Double = 0.5
    // Below: 2026-11-09, read only while `followsSystem` is off (the snapshot keeps the defaults otherwise).
    /// The clear material instead of the regular one.
    public var isClear = false
    /// The glass's own colour; nil = none.
    public var tintRGB: UInt32?
    /// 0…1: how strongly `tintRGB` tints.
    public var tintIntensity: Double = 0.35
    /// 0…1 of each glass view's own rounding; 1 = Telegram's.
    public var cornerFactor: Double = 1.0
    /// pt; 0 = the system's own blur. The system's glass only.
    public var blurRadius: Double = 0.0
    /// The glass answers a press.
    public var isInteractive = true

    public init() {
    }

    /// The tint of the glass is changed (else every glass view keeps Telegram's own).
    public var adjustsTint: Bool {
        if self.followsSystem {
            return false
        }
        return abs(self.transparency - 0.5) > 0.001 || self.isClear || (self.tintRGB != nil && self.tintIntensity > 0.001)
    }

    /// The glass is drawn with rounding of its own.
    public var adjustsShape: Bool {
        return !self.followsSystem && self.cornerFactor < 0.999
    }
}

/// Everything about RayGram's appearance that changes the theme or the layout of messages and
/// chrome, as one immutable value. Built once per settings change; the hot paths (cells, layout) read
/// `RGAppearanceSnapshot.current` — one lock-protected load, no disk, no JSON.
///
/// Decorations that do not need a relayout (animated backgrounds, snow, screen-edge blur) are not
/// part of it: they follow their own settings' signals, so they never rebuild the theme.
public struct RGAppearanceSnapshot: Equatable {
    // Theme
    public var amoled = false
    public var amoledKeyboard = false
    public var hideSeparators = false
    /// 0…1; 1 = the server's colors.
    public var nameColorSaturation: Double = 1.0
    public var readCheckRGB: UInt32?
    public var unreadCheckRGB: UInt32?
    public var checkColorsInChatList = false
    public var bubbles: RGBubbleAppearance?
    public var hideTails = false
    public var glass = RGGlassAppearance()

    // Messages
    public var wideChannelPosts = false
    public var secondsInTime = false
    public var hideReactionsInChats = false
    public var hideReactionsInChannels = false
    public var hideEdited = false
    public var hideTime = false
    public var hideIncomingFormatting = false
    public var hideOutgoingFormatting = false
    public var hideChannelComments = false
    public var hideViewCounts = false
    public var colorSwatches = false
    public var authorOnlineIndicator = false
    public var exactLastSeen = false
    public var tripleTapDelete: RGTripleTapDelete = .off
    public var noSelectionBlur = false
    /// 0.5…2.
    public var stickerScale: Double = 1.0
    public var stickerHideTime = false

    // Chat top bar
    public var hideBackButton = false
    public var hideTitlePanel = false
    public var hideAvatar = false
    public var hidePinnedMessages = false

    public init() {
    }

    /// All upstream: the theme transformer returns the PresentationData untouched.
    public var isDefault: Bool {
        return self == RGAppearanceSnapshot()
    }

    /// The parts that change the theme's colors or images (the rest only needs a relayout).
    public var changesThemeColors: Bool {
        if self.amoled || self.amoledKeyboard || self.hideSeparators {
            return true
        }
        if self.readCheckRGB != nil || self.unreadCheckRGB != nil {
            return true
        }
        if self.bubbles != nil {
            return true
        }
        return false
    }

    /// The current snapshot. Any thread; the hot path. Inside `withPreview` on the main thread —
    /// the preview's snapshot.
    public static var current: RGAppearanceSnapshot {
        if pthread_main_np() != 0, let preview = RGAppearanceSnapshotStore.mainThreadPreview {
            return preview
        }
        return RGAppearanceSnapshotStore.shared.current()
    }

    /// Runs `body` with `current` answering `snapshot` on the main thread only (other threads keep
    /// the real one): the menu's live preview lays its bubbles out with the values a slider is
    /// being dragged to, while the settings are written only on release. Main thread, synchronous.
    public static func withPreview(_ snapshot: RGAppearanceSnapshot, _ body: () -> Void) {
        assert(pthread_main_np() != 0)
        let previous = RGAppearanceSnapshotStore.mainThreadPreview
        RGAppearanceSnapshotStore.mainThreadPreview = snapshot
        body()
        RGAppearanceSnapshotStore.mainThreadPreview = previous
    }

    /// The snapshot as the settings would make it with these slider values (setting key → value):
    /// what a live preview shows while a slider is dragged.
    public static func make(overriding values: [String: Double]) -> RGAppearanceSnapshot {
        if values.isEmpty {
            return RGAppearanceSnapshot.current
        }
        return RGAppearanceSnapshot.make(double: { setting in
            return values[setting.key] ?? setting.value
        })
    }

    /// The current snapshot first, then every distinct one. Delivered on the writer's thread.
    public static var signal: Signal<RGAppearanceSnapshot, NoError> {
        return RGAppearanceSnapshotStore.shared.signal()
    }

    /// `double` reads the sliders (the stored value, or a preview's draft).
    static func make(double: (RGSetting<Double>) -> Double = { $0.value }) -> RGAppearanceSnapshot {
        var result = RGAppearanceSnapshot()

        result.amoled = RGAppearanceSettings.amoled.value
        result.amoledKeyboard = RGAppearanceSettings.amoledKeyboard.value
        result.hideSeparators = RGAppearanceSettings.hideSeparators.value
        result.nameColorSaturation = rgClamp(double(RGAppearanceSettings.nameColorSaturation) / 100.0, 0.0, 1.0)

        let readRGB = rgAppearanceParseColor(RGAppearanceSettings.readCheckColor.value)
        result.readCheckRGB = readRGB
        if RGAppearanceSettings.unreadCheckSameAsRead.value, let readRGB {
            result.unreadCheckRGB = readRGB
        } else {
            result.unreadCheckRGB = rgAppearanceParseColor(RGAppearanceSettings.unreadCheckColor.value)
        }
        result.checkColorsInChatList = readRGB != nil && RGAppearanceSettings.checkColorsInChatList.value

        if RGAppearanceSettings.bubbleEditor.value {
            result.bubbles = RGBubbleAppearance(
                incomingRadius: rgClamp(double(RGAppearanceSettings.bubbleIncomingRadius), 0.0, 16.0),
                outgoingRadius: rgClamp(double(RGAppearanceSettings.bubbleOutgoingRadius), 0.0, 16.0),
                padding: rgClamp(double(RGAppearanceSettings.bubblePadding), 0.0, 24.0),
                widthFraction: rgClamp(double(RGAppearanceSettings.bubbleWidth) / 100.0, 0.4, 1.0),
                backgroundAlpha: rgClamp(double(RGAppearanceSettings.bubbleBackgroundOpacity) / 100.0, 0.0, 1.0),
                outlineAlpha: rgClamp(double(RGAppearanceSettings.bubbleOutlineOpacity) / 100.0, 0.0, 1.0),
                outlineWidth: rgClamp(double(RGAppearanceSettings.bubbleOutlineWidth), 0.5, 3.0),
                outlineRGB: rgAppearanceParseColor(RGAppearanceSettings.bubbleOutlineColor.value),
                isGlass: RGBubbleStyle(rawValue: RGAppearanceSettings.bubbleStyle.value) == .glass,
                glassTransparency: rgClamp(double(RGAppearanceSettings.bubbleGlassTransparency) / 100.0, 0.0, 1.0)
            )
        }
        result.hideTails = RGAppearanceSettings.bubbleHideTails.value

        result.glass.usesTelegramGlass = RGGlassRuntime.systemGlassIsAvailable && RGGlassKind(rawValue: RGAppearanceSettings.glassKind.value) == .telegram
        result.glass.followsSystem = RGAppearanceSettings.glassFollowSystem.value
        if !result.glass.followsSystem {
            // While the glass follows the system its settings are hidden and mean nothing.
            result.glass.transparency = rgClamp(double(RGAppearanceSettings.glassTransparency) / 100.0, 0.0, 1.0)
            result.glass.isClear = RGGlassStyle(rawValue: RGAppearanceSettings.glassStyle.value) == .clear
            result.glass.tintRGB = rgAppearanceParseColor(RGAppearanceSettings.glassTintColor.value)
            result.glass.tintIntensity = rgClamp(double(RGAppearanceSettings.glassTintIntensity) / 100.0, 0.0, 1.0)
            result.glass.cornerFactor = rgClamp(double(RGAppearanceSettings.glassCornerRadius) / 100.0, 0.0, 1.0)
            result.glass.blurRadius = rgClamp(double(RGAppearanceSettings.glassBlur), 0.0, 20.0)
            result.glass.isInteractive = RGAppearanceSettings.glassInteractive.value
        }

        result.wideChannelPosts = RGAppearanceSettings.wideChannelPosts.value
        result.secondsInTime = RGAppearanceSettings.secondsInTime.value
        let hiddenReactions = RGHiddenReactions(rawValue: RGAppearanceSettings.hideReactions.value) ?? .off
        result.hideReactionsInChats = hiddenReactions.inChats
        result.hideReactionsInChannels = hiddenReactions.inChannels
        result.hideEdited = RGAppearanceSettings.hideEdited.value
        result.hideTime = RGAppearanceSettings.hideTime.value
        let hiddenFormatting = RGHiddenFormatting(rawValue: RGAppearanceSettings.hideFormatting.value) ?? .off
        result.hideIncomingFormatting = hiddenFormatting.inIncoming
        result.hideOutgoingFormatting = hiddenFormatting.inOutgoing
        result.hideChannelComments = RGAppearanceSettings.hideChannelComments.value
        result.hideViewCounts = RGAppearanceSettings.hideViewCounts.value
        result.colorSwatches = RGAppearanceSettings.colorSwatches.value
        result.authorOnlineIndicator = RGAppearanceSettings.authorOnlineIndicator.value
        result.exactLastSeen = RGAppearanceSettings.exactLastSeen.value
        result.tripleTapDelete = RGTripleTapDelete(rawValue: RGAppearanceSettings.tripleTapDelete.value) ?? .off
        result.noSelectionBlur = RGAppearanceSettings.noSelectionBlur.value
        result.stickerScale = rgClamp(double(RGAppearanceSettings.stickerSize) / 100.0, 0.5, 2.0)
        result.stickerHideTime = RGAppearanceSettings.stickerHideTime.value

        result.hideBackButton = RGAppearanceSettings.hideBackButton.value
        result.hideTitlePanel = RGAppearanceSettings.hideTitlePanel.value
        result.hideAvatar = RGAppearanceSettings.hideAvatar.value
        result.hidePinnedMessages = RGAppearanceSettings.hidePinnedMessages.value

        return result
    }
}

@inline(__always)
func rgClamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
    if value.isNaN {
        return lower
    }
    return min(upper, max(lower, value))
}

/// Holds the snapshot. Rebuilt from `RGSettingsStore.shared.revision`, which moves on every write
/// (one rebuild ≈ 60 lock-protected copies, i.e. microseconds, only on writes); subscribers see only
/// distinct snapshots, so a write to an unrelated setting changes nothing downstream.
final class RGAppearanceSnapshotStore {
    static let shared = RGAppearanceSnapshotStore()

    /// The menu preview's snapshot (`RGAppearanceSnapshot.withPreview`). Written and read on the
    /// main thread only (`current` checks the thread first), so other threads never see it.
    static var mainThreadPreview: RGAppearanceSnapshot?

    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private var value: RGAppearanceSnapshot?
    private var isObserving = false
    private let promise = ValuePromise<RGAppearanceSnapshot>(ignoreRepeated: true)
    private var disposable: Disposable?

    private init() {
        self.lock = UnsafeMutablePointer<os_unfair_lock>.allocate(capacity: 1)
        self.lock.initialize(to: os_unfair_lock())
    }

    func current() -> RGAppearanceSnapshot {
        os_unfair_lock_lock(self.lock)
        if let value = self.value {
            os_unfair_lock_unlock(self.lock)
            return value
        }
        let startObserving = !self.isObserving
        self.isObserving = true
        os_unfair_lock_unlock(self.lock)

        if startObserving {
            self.startObserving()
        }
        return self.storeIfNeeded(RGAppearanceSnapshot.make())
    }

    func signal() -> Signal<RGAppearanceSnapshot, NoError> {
        let _ = self.current()
        return self.promise.get()
    }

    private func startObserving() {
        // The revision signal delivers its current value synchronously: done outside the lock.
        let disposable = (RGSettingsStore.shared.revision
        |> distinctUntilChanged).start(next: { [weak self] _ in
            guard let self else {
                return
            }
            let updated = RGAppearanceSnapshot.make()
            os_unfair_lock_lock(self.lock)
            let changed = self.value != updated
            self.value = updated
            os_unfair_lock_unlock(self.lock)
            if changed {
                self.promise.set(updated)
            }
        })
        os_unfair_lock_lock(self.lock)
        self.disposable = disposable
        os_unfair_lock_unlock(self.lock)
    }

    private func storeIfNeeded(_ snapshot: RGAppearanceSnapshot) -> RGAppearanceSnapshot {
        os_unfair_lock_lock(self.lock)
        if let value = self.value {
            os_unfair_lock_unlock(self.lock)
            return value
        }
        self.value = snapshot
        os_unfair_lock_unlock(self.lock)
        self.promise.set(snapshot)
        return snapshot
    }
}

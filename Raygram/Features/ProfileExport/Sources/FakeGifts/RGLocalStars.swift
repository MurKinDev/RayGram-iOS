import Foundation
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import PromptUI
import RGCore
import RGSettingsMenu

// More › Fake gifts › Stars: «Локальные звёзды» — the Stars balance this device shows instead of the
// real one (`RGStarsHooks.displayedBalance` in TelegramCore; TON is not touched). Only the number on
// screen changes: what Stars pay for is still checked by the server against the real balance.
// Restored 2026-11-01 at the owner's word: the old client had it in «Кастомизация › Сообщения»
// (`GG.fontCustomization.localStarsBalance`), the remake had lost it.

enum RGLocalStars {
    /// nil = the real balance.
    static let balance = RGSetting<Int64?>("fakeGifts.localStars", default: nil)

    static let section = RGMenuSectionID("more.fakeGifts.stars")

    private static var settingDisposable: Disposable?

    static func declare() {
        let _ = RGLocalStars.balance
    }

    /// Main thread, before `RGHookRegistry.freeze()`.
    static func register() {
        RGStarsHooks.displayedBalance.register({ _ in
            return RGLocalStars.balance.value.map { StarsAmount(value: $0, nanos: 0) }
        })
        // A balance already on screen follows the change at once.
        RGLocalStars.settingDisposable = (RGLocalStars.balance.signal
        |> distinctUntilChanged).start(next: { _ in
            RGStarsHooks.invalidate()
        })

        RGMigrations.registerGlobal(id: "fakeGifts.localStars.v1") { legacy in
            let key = "GG.fontCustomization.localStarsBalance"
            if let number = legacy.object(key) as? NSNumber {
                RGLocalStars.balance.set(max(0, number.int64Value))
            }
            legacy.removeLegacyKey(key)
        }

        RGLocalStars.registerMenu()
    }

    private static func registerMenu() {
        RGMenuRegistry.register(section: RGMenuSectionDescriptor(
            id: RGLocalStars.section,
            screen: .tab(.moreFakeGifts),
            order: 300,
            header: { RGAppStrings.FakeGifts.Stars.header },
            footer: { _ in RGAppStrings.FakeGifts.Stars.footer }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "fakeGifts.localStars",
            section: RGLocalStars.section,
            order: 100,
            title: { RGAppStrings.FakeGifts.Stars.title },
            subtitle: { RGAppStrings.FakeGifts.Stars.info },
            icon: .bundle("Chat/Context Menu/Stars"),
            kind: .action({ context in
                RGLocalStars.edit(menuContext: context)
            }),
            searchKeywords: { [RGAppStrings.FakeGifts.Stars.keywords] },
            label: { context in
                guard let value = RGLocalStars.balance.value else {
                    return nil
                }
                return RGLocalStars.formatted(value, groupingSeparator: context.presentationData.dateTimeFormat.groupingSeparator)
            }
        ))
        RGMenuRegistry.register(RGMenuRow(
            id: "fakeGifts.localStars.reset",
            section: RGLocalStars.section,
            order: 200,
            title: { RGAppStrings.FakeGifts.Stars.reset },
            kind: .action({ _ in
                RGLocalStars.balance.set(nil)
            }),
            isVisible: { _ in RGLocalStars.balance.value != nil },
            isDestructive: true
        ))
    }

    private static func edit(menuContext: RGMenuContext) {
        let current = RGLocalStars.balance.value.map { "\($0)" }
        menuContext.present(promptController(context: menuContext.context, text: RGAppStrings.FakeGifts.Stars.title, subtitle: RGAppStrings.FakeGifts.Stars.promptText, value: current, placeholder: RGAppStrings.FakeGifts.Stars.placeholder, characterLimit: 32, apply: { value in
            guard let value else {
                return
            }
            RGLocalStars.balance.set(RGLocalStars.parse(value))
        }))
    }

    /// The digits of `text` as a balance, at most `Int64.max`; nil when there are none (the real
    /// balance again).
    static func parse(_ text: String) -> Int64? {
        var result: Int64?
        for scalar in text.unicodeScalars {
            guard scalar.value >= 48 && scalar.value <= 57 else {
                continue
            }
            let digit = Int64(scalar.value - 48)
            let value = result ?? 0
            if value > (Int64.max - digit) / 10 {
                return Int64.max
            }
            result = value * 10 + digit
        }
        return result
    }

    static func formatted(_ value: Int64, groupingSeparator: String) -> String {
        let digits = String(value)
        var result = ""
        for (index, character) in digits.enumerated() {
            if index > 0 && (digits.count - index) % 3 == 0 {
                result += groupingSeparator
            }
            result.append(character)
        }
        return result
    }
}

import Foundation

/// All inputs are in the overlay's coordinates, including the keyboard top.
struct RGRayQuickLayout {
    static let sideInset: CGFloat = 16
    static let maxWidth: CGFloat = 680

    static func top(titleBottom: CGFloat, panelsBottom: CGFloat?) -> CGFloat {
        max(titleBottom + 14, (panelsBottom ?? 0) + 8)
    }

    let origin: CGFloat
    let height: CGFloat
    let fitsKeyboard: Bool
    let fitsScreen: Bool

    init(titleBottom: CGFloat, panelsBottom: CGFloat?, screenBottom: CGFloat, keyboardTop: CGFloat?,
         input: CGFloat, content: CGFloat, needsSpace: Bool) {
        // Never slide behind the pin to make room for the keyboard. In a
        // short landscape viewport the caller can dismiss it or expand Ray.
        let top = Self.top(titleBottom: titleBottom, panelsBottom: panelsBottom)
        let bottom = min(keyboardTop ?? screenBottom, screenBottom)
        let fits = bottom - top >= input + (needsSpace ? 96 : 0) + 8
        let available = max(input, (fits ? bottom : screenBottom) - top - 8)
        let limit = min(available, max(input + 104, available * (needsSpace ? 0.9 : 0.62)))
        self.origin = top
        self.height = min(input + max(0, content), limit)
        self.fitsKeyboard = fits
        self.fitsScreen = screenBottom - top >= input + 8
    }
}

import Foundation
import RGCore

// Settings of «Приватность › Подмены»: the number and the profile substitutions, both per account
// and on this device only. Toggles default to off.

public enum RGNetworkSpoofSettings {
    // MARK: Phone number (this device only)
    public static let fakePhoneEnabled = RGAccountSetting<Bool>("networkSpoof.fakePhoneEnabled", default: false)
    /// Digits only, up to 15.
    public static let fakePhone = RGAccountSetting<String>("networkSpoof.fakePhone", default: "")

    // MARK: Profile substitution (this device only)
    public static let profileRedirectEnabled = RGAccountSetting<Bool>("networkSpoof.profileRedirectEnabled", default: false)
    /// Source peer (`RGPeerKey.stringValue`) → the peer whose profile opens instead.
    public static let profileRedirects = RGAccountSetting<[String: RGPeerKey]>("networkSpoof.profileRedirects", default: [:])

    static func declare() {
        let _ = RGNetworkSpoofSettings.fakePhoneEnabled
        let _ = RGNetworkSpoofSettings.fakePhone
        let _ = RGNetworkSpoofSettings.profileRedirectEnabled
        let _ = RGNetworkSpoofSettings.profileRedirects
    }
}

// Compiled into TelegramCore (filegroup //RayGram/RGHooks:TelegramCoreHookSources).
// Network points: initConnection parameters (device spoofing), upload / download part
// tuning, whether the configured proxy is used right now (VPN).

import Foundation
import Postbox
import SwiftSignalKit
import MtProtoKit
import RGCore

/// The `initConnection` fields a feature may change. nil = keep upstream's value.
public struct RGInitConnectionParameters: Equatable {
    public var deviceModel: String?
    public var appVersion: String?
    public var langPack: String?
    public var langPackCode: String?
    /// Not applied yet: `MTApiEnvironment` has no override for these (MtProtoKit change,
    /// see HOOKS.md → requests). Kept so features declare the whole set once.
    public var systemVersion: String?
    public var systemLangCode: String?

    public init(deviceModel: String? = nil, appVersion: String? = nil, langPack: String? = nil, langPackCode: String? = nil, systemVersion: String? = nil, systemLangCode: String? = nil) {
        self.deviceModel = deviceModel
        self.appVersion = appVersion
        self.langPack = langPack
        self.langPackCode = langPackCode
        self.systemVersion = systemVersion
        self.systemLangCode = systemLangCode
    }
}

public struct RGInitConnectionContext {
    /// nil while signing in (no account record yet is never the case for `initializedNetwork`,
    /// but the account may be unauthorized).
    public let accountId: AccountRecordId
    public let isSupplementary: Bool
    public let isTestingEnvironment: Bool
    /// The values upstream is about to send.
    public let current: RGInitConnectionParameters
}

public struct RGUploadParameters: Equatable {
    public var useLargerParts: Bool
    public var increaseParallelParts: Bool
    public let hintFileSize: Int64?
    public let isEncrypted: Bool
}

public struct RGDownloadParameters: Equatable {
    public var partSize: Int64
    public var pendingParts: Int
    public let fileSize: Int64?
}

public enum RGNetworkHooks {
    /// Transformer of the initConnection fields when an account's network starts (app,
    /// notification service, share). Applied once per network; a change applies on the next start.
    public static let initConnection = RGHookPoint<(inout RGInitConnectionParameters, RGInitConnectionContext) -> Void>("network.initConnection")

    /// Transformer of upload part parameters (`multipartUpload`).
    public static let uploadParameters = RGHookPoint<(inout RGUploadParameters) -> Void>("network.uploadParameters")

    /// Transformer of download part size / parallelism for large files (FetchV2, MultipartFetch).
    /// The server requires part sizes divisible by 4 KB that divide 1 MB.
    public static let downloadParameters = RGHookPoint<(inout RGDownloadParameters) -> Void>("network.downloadParameters")

    /// Policy: `false` = the configured proxy is not used right now (e.g. "do not use the proxy
    /// while a VPN is up"). Asked by `ProxySettings.effectiveActiveServer`, so every consumer
    /// (MTProto, calls, RGNetwork, the UI) sees the same answer. Must be a cheap snapshot read.
    public static let useProxy = RGHookPoint<(ProxyServerSettings) -> Bool?>("network.useProxy")

    /// Features call this when an answer of `useProxy` may have changed (VPN went up / down):
    /// accounts re-read the proxy settings.
    public static func proxyPolicyDidChange() {
        let _ = rgProxyPolicyRevision.modify { $0 &+ 1 }
        rgProxyPolicyRevisionPromise.set(rgProxyPolicyRevision.with { $0 })
    }
}

private let rgProxyPolicyRevision = Atomic<Int>(value: 0)
private let rgProxyPolicyRevisionPromise = ValuePromise<Int>(0, ignoreRepeated: true)

// MARK: - Call-site helpers (TelegramCore internal)

func rgApplyInitConnectionParameters(_ environment: MTApiEnvironment, accountId: AccountRecordId, supplementary: Bool, testingEnvironment: Bool) -> MTApiEnvironment {
    if RGNetworkHooks.initConnection.isEmpty {
        return environment
    }
    let current = RGInitConnectionParameters(deviceModel: environment.deviceModel, appVersion: environment.appVersion, langPack: environment.langPack, langPackCode: environment.langPackCode, systemVersion: environment.systemVersion, systemLangCode: environment.systemLangCode)
    var updated = current
    let context = RGInitConnectionContext(accountId: accountId, isSupplementary: supplementary, isTestingEnvironment: testingEnvironment, current: current)
    for handler in RGNetworkHooks.initConnection.handlers {
        handler(&updated, context)
    }
    if updated == current {
        return environment
    }
    var result = environment
    if updated.deviceModel != current.deviceModel {
        // The device model is fixed at init: rebuild the environment, copying every field the
        // way MTApiEnvironment's own `withUpdated…` methods do.
        let rebuilt = MTApiEnvironment(deviceModelName: updated.deviceModel)
        rebuilt.apiId = environment.apiId
        rebuilt.appVersion = environment.appVersion
        rebuilt.layer = environment.layer
        rebuilt.langPack = environment.langPack
        rebuilt.disableUpdates = environment.disableUpdates
        rebuilt.tcpPayloadPrefix = environment.tcpPayloadPrefix
        rebuilt.datacenterAddressOverrides = environment.datacenterAddressOverrides
        rebuilt.accessHostOverride = environment.accessHostOverride
        result = rebuilt
            .withUpdatedLangPackCode(environment.langPackCode)
            .withUpdatedSocksProxySettings(environment.socksProxySettings)
            .withUpdatedNetworkSettings(environment.networkSettings)
            .withUpdatedSystemCode(environment.systemCode)
    }
    if let appVersion = updated.appVersion, appVersion != current.appVersion {
        result.appVersion = appVersion
    }
    if let langPack = updated.langPack, langPack != current.langPack {
        result.langPack = langPack
    }
    // Copying through withUpdatedLangPackCode recomputes apiInitializationHash after the setters.
    return result.withUpdatedLangPackCode(updated.langPackCode ?? result.langPackCode)
}

func rgUploadParameters(useLargerParts: Bool, increaseParallelParts: Bool, hintFileSize: Int64?, encrypt: Bool) -> (Bool, Bool) {
    if RGNetworkHooks.uploadParameters.isEmpty {
        return (useLargerParts, increaseParallelParts)
    }
    var value = RGUploadParameters(useLargerParts: useLargerParts, increaseParallelParts: increaseParallelParts, hintFileSize: hintFileSize, isEncrypted: encrypt)
    for handler in RGNetworkHooks.uploadParameters.handlers {
        handler(&value)
    }
    return (value.useLargerParts, value.increaseParallelParts)
}

func rgDownloadPartSize(_ partSize: Int64, fileSize: Int64?) -> Int64 {
    if RGNetworkHooks.downloadParameters.isEmpty {
        return partSize
    }
    var value = RGDownloadParameters(partSize: partSize, pendingParts: 0, fileSize: fileSize)
    for handler in RGNetworkHooks.downloadParameters.handlers {
        handler(&value)
    }
    return value.partSize
}

func rgDownloadPendingParts(_ pendingParts: Int, fileSize: Int64?) -> Int {
    if RGNetworkHooks.downloadParameters.isEmpty {
        return pendingParts
    }
    var value = RGDownloadParameters(partSize: 0, pendingParts: pendingParts, fileSize: fileSize)
    for handler in RGNetworkHooks.downloadParameters.handlers {
        handler(&value)
    }
    return max(1, value.pendingParts)
}

func rgShouldUseProxy(_ server: ProxyServerSettings) -> Bool {
    if RGNetworkHooks.useProxy.isEmpty {
        return true
    }
    for handler in RGNetworkHooks.useProxy.handlers {
        if let value = handler(server) {
            return value
        }
    }
    return true
}

/// Re-emits `signal`'s latest value whenever `RGNetworkHooks.proxyPolicyDidChange()` is called.
func rgWithProxyPolicyUpdates<T>(_ signal: Signal<T, NoError>) -> Signal<T, NoError> {
    if RGNetworkHooks.useProxy.isEmpty {
        return signal
    }
    return combineLatest(signal, rgProxyPolicyRevisionPromise.get())
    |> map { value, _ -> T in
        return value
    }
}

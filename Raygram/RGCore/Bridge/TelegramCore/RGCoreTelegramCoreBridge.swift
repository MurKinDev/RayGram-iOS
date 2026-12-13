// Compiled into TelegramCore (filegroup //RayGram/RGCore:TelegramCoreBridgeSources): the parts of
// RGCore that need TelegramCore / Postbox types. RGCore itself can not see them, since
// TelegramCore depends on RGCore.

import Foundation
import Postbox
import SwiftSignalKit
import RGCore

// MARK: - Canonical keys

public extension AccountRecordId {
    /// The account's RayGram key (same raw value).
    var rg: RGAccountID {
        return RGAccountID(rawValue: self.int64)
    }

    init(rg: RGAccountID) {
        self.init(rawValue: rg.rawValue)
    }
}

public extension PeerId {
    /// The whole PeerId, namespace included. Use this, never `toInt64()`, as a stored key.
    var rgKey: RGPeerKey {
        guard let key = RGPeerKey(namespace: self.namespace._internalGetInt32Value(), id: self.id._internalGetInt64Value()) else {
            preconditionFailure("PeerId namespace out of range")
        }
        return key
    }

    init(rgKey: RGPeerKey) {
        self.init(namespace: PeerId.Namespace._internalFromInt32Value(rgKey.namespace), id: PeerId.Id._internalFromInt64Value(rgKey.id))
    }
}

public extension MessageId {
    /// Peer, message namespace and id.
    var rgKey: RGMessageKey {
        return RGMessageKey(peer: self.peerId.rgKey, namespace: self.namespace, id: self.id)
    }

    init(rgKey: RGMessageKey) {
        self.init(peerId: PeerId(rgKey: rgKey.peer), namespace: rgKey.namespace, id: rgKey.id)
    }
}

// MARK: - Account lifecycle

/// RAY hook target: call from `Account.init`, before the account's network starts. Loads the
/// account's RayGram settings (`<basePath>/raygram/settings.json`) and runs its migrations.
public func rgCoreAccountDidLoad(id: AccountRecordId, basePath: String) {
    #if DEBUG
    rgCoreBridgeSelfCheckOnce()
    #endif
    RGSettingsStore.shared.registerAccount(id.rg, basePath: basePath)
}

/// RAY hook target: call right after `rgCoreAccountDidLoad`, once the account's own peer is known
/// (`Account.init`, the notification service's standalone state manager). Runs the account's
/// migrations of old data keyed by that peer (`RGMigrations.registerAccountPeer`, app only).
public func rgCoreAccountPeerDidLoad(id: AccountRecordId, peerId: PeerId) {
    RGMigrations.accountPeerDidLoad(id.rg, peer: peerId.rgKey)
}

/// RAY hook target: call when the account is logged out / removed.
public func rgCoreAccountWillBeRemoved(id: AccountRecordId) {
    RGSettingsStore.shared.unregisterAccount(id.rg)
}

// MARK: - Proxy for RGNetwork

/// The SOCKS5 proxy for RayGram's own requests, or nil (MTProxy and WEB proxies can not carry
/// a `URLSession` request).
public func rgProxy(from server: ProxyServerSettings?) -> RGProxy? {
    guard let server = server else {
        return nil
    }
    switch server.connection {
    case let .socks5(username, password):
        return .socks5(host: server.host, port: Int(server.port), username: username, password: password)
    case .mtp, .web:
        return nil
    }
}

private struct RGProxyBridgeState {
    let proxy: RGProxy?
    let isDirectConnectionAllowed: Bool
}

// Do not fall back to a direct connection before the account manager has emitted proxy settings.
private let rgProxyBridgeState = Atomic<RGProxyBridgeState>(value: RGProxyBridgeState(proxy: nil, isDirectConnectionAllowed: false))
private let rgProxyBridgeAttached = Atomic<Bool>(value: false)
private let rgProxyBridgeDisposable = MetaDisposable()

/// RAY hook target: call once after the `AccountManager` is created (app and extensions).
/// Keeps `RGNetwork.shared` on the user's active proxy: SOCKS5 is used, any other active proxy
/// blocks direct requests. Later calls do nothing.
public func rgCoreAttachProxySettings(accountManager: AccountManager<TelegramAccountManagerTypes>) {
    if rgProxyBridgeAttached.swap(true) {
        return
    }
    RGNetwork.shared.proxyProvider = {
        return rgProxyBridgeState.with { state in
            return state.proxy
        }
    }
    RGNetwork.shared.isDirectConnectionAllowedProvider = {
        return rgProxyBridgeState.with { state in
            return state.isDirectConnectionAllowed
        }
    }
    rgProxyBridgeDisposable.set((accountManager.sharedData(keys: [SharedDataKeys.proxySettings])
    |> map { sharedData -> ProxyServerSettings? in
        return sharedData.entries[SharedDataKeys.proxySettings]?.get(ProxySettings.self)?.effectiveActiveServer
    }
    |> distinctUntilChanged).start(next: { server in
        let state = RGProxyBridgeState(proxy: rgProxy(from: server), isDirectConnectionAllowed: server == nil)
        let _ = rgProxyBridgeState.swap(state)
    }))
}

// MARK: - Debug self-check

#if DEBUG
private let rgCoreBridgeSelfChecked = Atomic<Bool>(value: false)

/// RGLegacyKeys mirrors the bit layout of `PeerId(Int64)`; make sure it still does.
private func rgCoreBridgeSelfCheckOnce() {
    if rgCoreBridgeSelfChecked.swap(true) {
        return
    }
    let samples: [PeerId] = [
        PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(777000)),
        PeerId(namespace: Namespaces.Peer.CloudGroup, id: PeerId.Id._internalFromInt64Value(123456789)),
        PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(1234567890123)),
        PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(-5)),
        PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(5000000000))
    ]
    for peerId in samples {
        assert(RGLegacyKeys.peerKey(fromLegacyInt64: peerId.toInt64()) == peerId.rgKey, "RGLegacyKeys diverged from PeerId(Int64)")
        assert(RGLegacyKeys.legacyInt64(of: peerId.rgKey) == peerId.toInt64(), "RGLegacyKeys diverged from PeerId.toInt64()")
        assert(PeerId(rgKey: peerId.rgKey) == peerId, "PeerId(rgKey:) does not round-trip")
    }
}
#endif

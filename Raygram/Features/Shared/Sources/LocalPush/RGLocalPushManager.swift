import Foundation
import UIKit
import UserNotifications
import AVFoundation
import Postbox
import TelegramCore
import RGCore
import SwiftSignalKit

/// Local push notifications for sideloaded builds: free certificates carry no `aps-environment`,
/// so APNs never delivers anything. Instead, a silent audio stream keeps the process (and with
/// it the MTProto connection) alive in the background, and incoming messages observed through
/// `RGUpdateHooks.messagesWillBeStored` become UNUserNotificationCenter notifications.
///
/// Tap navigation needs no new code: the userInfo keys are the upstream push keys
/// («accountId», «peerId», «messageId.namespace», «messageId.id»), so the existing AppDelegate
/// handling opens the chat and switches accounts exactly like a remote push would.
public enum RGLocalPushSettings {
    /// App-only decision; extensions never read it.
    public static let backgroundNotifications = RGSetting<Bool>("localPush.backgroundNotifications", default: false, scope: .global)
}

public enum RGLocalPushShared {
    /// Called from `RGFeaturesShared.registerZones()`: main thread at launch, before
    /// `RGHookRegistry.freeze()`.
    public static func register() {
        let _ = RGLocalPushSettings.backgroundNotifications.value
        // Extensions must not start audio sessions or schedule notifications.
        guard RGCore.environment?.process.isApp == true else {
            return
        }
        RGUpdateHooks.messagesWillBeStored.register({ request in
            RGLocalPushManager.shared.handleStoreRequest(request)
        })
        RGLocalPushManager.shared.start()
    }

    /// Short state for the settings row subtitle: what is blocking the notifications right
    /// now, if anything. Empty string when there is nothing to report.
    public static func statusLabel() -> String {
        guard RGLocalPushSettings.backgroundNotifications.value else {
            return ""
        }
        if RGLocalPushManager.shared.isPermissionDenied {
            return RGAppStrings.LocalPush.Menu.statusNoPermission
        }
        if RGLocalPushManager.shared.isRemotePushActive {
            return ""
        }
        return RGAppStrings.LocalPush.Menu.statusReady
    }
}

private final class RGLocalPushManager: NSObject {
    static let shared = RGLocalPushManager()

    /// A message worth a notification, projected inside the Postbox transaction (the handler
    /// contract: no UserDefaults, no files inside a transaction — everything needed is read
    /// here, the scheduling side decides nothing about messages).
    private struct Candidate {
        let accountId: Int64
        let peerId: Int64
        let namespace: Int32
        let messageId: Int32
        let title: String
        let subtitle: String?
        let body: String
    }

    private struct ShownKey: Hashable {
        let accountId: Int64
        let peerId: Int64
        let namespace: Int32
        let messageId: Int32
    }

    /// Already-scheduled notifications (reconnect replays must not double-banner). Confined
    /// to the main queue, where the hook hands its candidates over.
    private var shownKeys = Set<ShownKey>()

    private var audioPlayer: AVAudioPlayer?
    private var observers: [NSObjectProtocol] = []
    private var settingsDisposable: Disposable?
    private var watchdog: Foundation.Timer?
    private var keepAliveWanted = false
    private var permissionDenied = false

    var isKeepAliveActive: Bool {
        return self.audioPlayer != nil
    }

    var isPermissionDenied: Bool {
        return self.permissionDenied
    }

    /// APNs is alive (proper signing carries aps-environment, e.g. the upstream bundle id):
    /// native pushes deliver instantly and the local pipeline would double-banner — stand down.
    /// Main thread only (UIApplication property).
    var isRemotePushActive: Bool {
        return UIApplication.shared.isRegisteredForRemoteNotifications
    }

    // MARK: Setup

    /// Main thread (registerZones).
    func start() {
        let center = NotificationCenter.default
        self.observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main, using: { [weak self] _ in
            self?.updateKeepAlive()
        }))
        self.observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main, using: { [weak self] _ in
            self?.updateKeepAlive()
        }))
        self.observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main, using: { [weak self] note in
            self?.handleInterruption(note)
        }))
        self.observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main, using: { [weak self] _ in
            self?.audioPlayer = nil
            self?.updateKeepAlive()
        }))
        // Bluetooth disconnects, headphone unplug, Telegram's own audio taking over: re-arm.
        self.observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main, using: { [weak self] _ in
            self?.updateKeepAlive()
        }))
        self.settingsDisposable = (RGLocalPushSettings.backgroundNotifications.signal
        |> deliverOnMainQueue).start(next: { [weak self] enabled in
            guard let self else {
                return
            }
            if enabled {
                self.requestAuthorization()
            }
            self.updateKeepAlive()
        })
        if RGLocalPushSettings.backgroundNotifications.value {
            self.requestAuthorization()
        }
        RGLog.debug("localPush", "registered, enabled=\(RGLocalPushSettings.backgroundNotifications.value)")
    }

    deinit {
        for observer in self.observers {
            NotificationCenter.default.removeObserver(observer)
        }
        self.settingsDisposable?.dispose()
        self.watchdog?.invalidate()
    }

    private func requestAuthorization() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge], completionHandler: { [weak self] granted, _ in
            DispatchQueue.main.async {
                self?.permissionDenied = !granted
                if !granted {
                    RGLog.error("localPush", "notifications permission denied")
                }
            }
        })
    }

    // MARK: Hook (inside the Postbox transaction, any thread)

    func handleStoreRequest(_ request: RGMessageStoreRequest) {
        guard RGLocalPushSettings.backgroundNotifications.value else {
            return
        }
        let accountPeerId = request.accountPeerId
        let now = Int32(Date().timeIntervalSince1970)
        var candidates: [Candidate] = []
        for message in request.messages {
            guard case let .Id(id) = message.id else {
                continue
            }
            guard message.flags.contains(.Incoming) else {
                continue
            }
            // Only fresh messages: history fetches and replays must not banner (allow modest forward clock skew).
            guard message.timestamp >= now - 90, message.timestamp <= now + 3600 else {
                continue
            }
            // Own message echoed from another device.
            if let authorId = message.authorId, authorId == accountPeerId {
                continue
            }
            if message.flags.contains(.WasScheduled) {
                continue
            }
            if message.text.isEmpty && message.media.isEmpty {
                continue
            }
            let rawPeer = request.transaction.getPeer(id.peerId)
            // Muted chats stay silent (respect both explicit per-chat mutes and global notification settings for `.default`).
            let peerSettings = request.transaction.getPeerNotificationSettings(id: id.peerId) as? TelegramPeerNotificationSettings
            if let settings = peerSettings, case let .muted(until) = settings.muteState, until > now {
                continue
            }
            let muteState = peerSettings?.muteState ?? .default
            if case .default = muteState, let rawPeer, !request.transaction.getGlobalNotificationSettings().defaultIncludePeer(rawPeer) {
                continue
            }

            guard let accountId = request.accountId?.int64 else {
                continue
            }
            var peer = rawPeer
            if let secretChat = peer as? TelegramSecretChat {
                peer = request.transaction.getPeer(secretChat.regularPeerId)
            }
            let title = peer?.debugDisplayTitle ?? ""
            if title.isEmpty {
                continue
            }
            // In groups the banner shows the author under the chat title.
            var subtitle: String? = nil
            if let authorId = message.authorId, authorId != id.peerId, let author = request.transaction.getPeer(authorId) {
                let authorTitle = author.debugDisplayTitle
                if !authorTitle.isEmpty {
                    subtitle = authorTitle
                }
            }

            candidates.append(Candidate(
                accountId: accountId,
                peerId: id.peerId.toInt64(),
                namespace: id.namespace,
                messageId: id.id,
                title: title,
                subtitle: subtitle,
                body: RGLocalPushManager.body(for: message)
            ))
        }
        guard !candidates.isEmpty else {
            return
        }
        RGLog.debug("localPush", "hook produced \(candidates.count) candidate(s)")
        DispatchQueue.main.async { [weak self] in
            self?.schedule(candidates: candidates)
        }
    }

    private static func body(for message: StoreMessage) -> String {
        if !message.text.isEmpty {
            return message.text
        }
        // Media placeholder; the token vocabulary is the anti-delete one (rgAntiDeleteMediaToken).
        switch rgAntiDeleteMediaToken(message.media) {
        case "photo":
            return RGAppStrings.LocalPush.Media.photo
        case "round":
            return RGAppStrings.LocalPush.Media.roundVideo
        case "voice":
            return RGAppStrings.LocalPush.Media.voice
        case "sticker":
            return RGAppStrings.LocalPush.Media.sticker
        case "video":
            return RGAppStrings.LocalPush.Media.video
        case "audio":
            return RGAppStrings.LocalPush.Media.audio
        case "location":
            return RGAppStrings.LocalPush.Media.location
        case "contact":
            return RGAppStrings.LocalPush.Media.contact
        case "poll":
            return RGAppStrings.LocalPush.Media.poll
        case let token where token?.hasPrefix("file:") == true || token == "file":
            return RGAppStrings.LocalPush.Media.file
        default:
            return ""
        }
    }

    // MARK: Scheduling (main queue)

    private func schedule(candidates: [Candidate]) {
        guard RGLocalPushSettings.backgroundNotifications.value else {
            return
        }
        // While the app is open, Telegram's own in-app banners do the job.
        guard UIApplication.shared.applicationState != .active else {
            RGLog.debug("localPush", "skipped: app is active")
            return
        }
        // Native APNs pushes handle everything when the signature carries aps-environment.
        guard !self.isRemotePushActive else {
            RGLog.debug("localPush", "skipped: APNs pushes are active")
            return
        }
        let center = UNUserNotificationCenter.current()
        var badge = UIApplication.shared.applicationIconBadgeNumber
        for candidate in candidates {
            let key = ShownKey(accountId: candidate.accountId, peerId: candidate.peerId, namespace: candidate.namespace, messageId: candidate.messageId)
            if self.shownKeys.contains(key) {
                continue
            }
            self.shownKeys.insert(key)
            if self.shownKeys.count > 2048 {
                self.shownKeys.removeAll()
                self.shownKeys.insert(key)
            }
            let content = UNMutableNotificationContent()
            content.title = candidate.title
            if let subtitle = candidate.subtitle {
                content.subtitle = subtitle
            }
            content.body = candidate.body
            content.sound = .default
            badge += 1
            content.badge = NSNumber(value: badge)
            // «c» is the upstream repliable-message category: tapping opens the message and
            // the notification actions (reply) work as with remote pushes.
            content.categoryIdentifier = "c"
            content.threadIdentifier = "\(candidate.peerId)"
            content.userInfo = [
                "accountId": candidate.accountId,
                "peerId": candidate.peerId,
                "messageId.namespace": candidate.namespace,
                "messageId.id": candidate.messageId
            ]
            let request = UNNotificationRequest(identifier: "\(candidate.accountId)_\(candidate.peerId)_\(candidate.messageId)", content: content, trigger: nil)
            center.add(request, withCompletionHandler: { _ in
            })
        }
    }

    // MARK: Background keep-alive (silent audio)

    private func updateKeepAlive() {
        let wanted = RGLocalPushSettings.backgroundNotifications.value
            && UIApplication.shared.applicationState == .background
            && !self.isRemotePushActive
        self.keepAliveWanted = wanted
        if wanted {
            self.startKeepAlive()
            self.startWatchdog()
        } else {
            self.stopWatchdog()
            self.stopKeepAlive()
        }
    }

    /// While in the background, re-arms the silent stream every few seconds: interruptions,
    /// route changes or Telegram's own audio manager can stop it, and a stopped stream means
    /// the system freezes the process within ~30 seconds.
    private func startWatchdog() {
        guard self.watchdog == nil else {
            return
        }
        self.watchdog = Foundation.Timer.scheduledTimer(withTimeInterval: 8.0, repeats: true, block: { [weak self] _ in
            guard let self, self.keepAliveWanted else {
                return
            }
            self.startKeepAlive()
        })
    }

    private func stopWatchdog() {
        self.watchdog?.invalidate()
        self.watchdog = nil
    }

    private func startKeepAlive() {
        if let player = self.audioPlayer {
            // An interruption may have stopped the loop; just resume it.
            if !player.isPlaying {
                player.play()
            }
            return
        }
        let session = AVAudioSession.sharedInstance()
        if session.category == .playAndRecord || session.category == .record {
            return
        }
        do {
            // .mixWithOthers: never stop the user's music or podcasts in other apps.
            try session.setCategory(.playback, mode: .default, options: [.mixWithOthers])
            try session.setActive(true)
            let player = try AVAudioPlayer(data: RGLocalPushManager.silentWavData)
            player.numberOfLoops = -1
            // 0.01, not 0.0: keep it unambiguously "audible content" for the system while the
            // PCM data itself is pure silence, so nothing can be heard anyway.
            player.volume = 0.01
            guard player.play() else {
                try? session.setActive(false, options: [])
                RGLog.warning("localPush", "player.play() returned false")
                return
            }
            self.audioPlayer = player
            RGLog.debug("localPush", "keep-alive started")
        } catch {
            RGLog.error("localPush", "keep-alive audio failed: \(error)")
        }
    }

    private func stopKeepAlive() {
        guard let player = self.audioPlayer else {
            return
        }
        self.audioPlayer = nil
        player.stop()
        // .notifyOthersOnDeactivation: music apps paused by the session resume (avoid clobbering active call/record sessions).
        let session = AVAudioSession.sharedInstance()
        if session.category == .playback {
            try? session.setActive(false, options: [.notifyOthersOnDeactivation])
        }
        RGLog.debug("localPush", "keep-alive stopped")
    }

    private func handleInterruption(_ note: Notification) {
        guard let userInfo = note.userInfo, let typeValue = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt, let type = AVAudioSession.InterruptionType(rawValue: typeValue) else {
            return
        }
        if type == .ended {
            // A phone call (system or Telegram) took the session: resume once it ends and the
            // app is still in the background.
            self.updateKeepAlive()
        }
    }

    // MARK: Silence

    private static let silentWavData = RGLocalPushManager.makeSilentWavData()

    /// One second of silence: PCM 16-bit mono 8 kHz — the cheapest stream iOS accepts.
    private static func makeSilentWavData() -> Data {
        let sampleRate = 8000
        let bytesPerSample = 2
        let dataSize = sampleRate * bytesPerSample
        var data = Data()
        data.append(RGLocalPushManager.ascii("RIFF"))
        RGLocalPushManager.appendUInt32(&data, UInt32(36 + dataSize))
        data.append(RGLocalPushManager.ascii("WAVE"))
        data.append(RGLocalPushManager.ascii("fmt "))
        RGLocalPushManager.appendUInt32(&data, 16) // chunk size
        RGLocalPushManager.appendUInt16(&data, 1) // PCM
        RGLocalPushManager.appendUInt16(&data, 1) // mono
        RGLocalPushManager.appendUInt32(&data, UInt32(sampleRate))
        RGLocalPushManager.appendUInt32(&data, UInt32(sampleRate * bytesPerSample)) // byte rate
        RGLocalPushManager.appendUInt16(&data, UInt16(bytesPerSample)) // block align
        RGLocalPushManager.appendUInt16(&data, 16) // bits per sample
        data.append(RGLocalPushManager.ascii("data"))
        RGLocalPushManager.appendUInt32(&data, UInt32(dataSize))
        data.append(Data(count: dataSize)) // zeros = silence
        return data
    }

    private static func ascii(_ string: String) -> Data {
        return string.data(using: .ascii)!
    }

    private static func appendUInt16(_ data: inout Data, _ value: UInt16) {
        let little = value.littleEndian
        data.append(UInt8(little & 0xFF))
        data.append(UInt8((little >> 8) & 0xFF))
    }

    private static func appendUInt32(_ data: inout Data, _ value: UInt32) {
        let little = value.littleEndian
        data.append(UInt8(little & 0xFF))
        data.append(UInt8((little >> 8) & 0xFF))
        data.append(UInt8((little >> 16) & 0xFF))
        data.append(UInt8((little >> 24) & 0xFF))
    }
}

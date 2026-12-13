import Foundation

public final class LoginDiagnostics {
    public static let shared = LoginDiagnostics()

    public enum Event: String, Codable {
        case appStarted
        case codeCheckStarted
        case passwordCheckStarted
        case serverAuthorized
        case passwordRequired
        case signUpRequired
        case checkRejected
        case postboxCommitFinished
        case accountPromoted
        case authorizedContextCreated
        case chatsReady
        case networkAuthorizationRejected
        case accountLoggedOut
        case loginScreenShown
    }

    enum Failure: String, Codable {
        case authKeyUnregistered = "401 AUTH_KEY_UNREGISTERED"
        case authKeyDuplicated = "406 AUTH_KEY_DUPLICATED"
        case authKeyPermEmpty = "401 AUTH_KEY_PERM_EMPTY"
        case sessionRevoked = "401 SESSION_REVOKED"
        case sessionExpired = "401 SESSION_EXPIRED"
        case userDeactivated = "401 USER_DEACTIVATED"
        case invalidCode = "INVALID_CODE"
        case expiredCode = "EXPIRED_CODE"
        case invalidPassword = "INVALID_PASSWORD"
        case floodWait = "FLOOD_WAIT"
        case decodingFailed = "DECODING_FAILED"
        case unknown = "UNKNOWN"

        init(rpcCode: Int32, description: String?) {
            switch (rpcCode, description) {
            case (401, "AUTH_KEY_UNREGISTERED"):
                self = .authKeyUnregistered
            case (406, "AUTH_KEY_DUPLICATED"):
                self = .authKeyDuplicated
            case (401, "AUTH_KEY_PERM_EMPTY"):
                self = .authKeyPermEmpty
            case (401, "SESSION_REVOKED"):
                self = .sessionRevoked
            case (401, "SESSION_EXPIRED"):
                self = .sessionExpired
            case (401, "USER_DEACTIVATED"), (401, "USER_DEACTIVATED_BAN"):
                self = .userDeactivated
            case (_, "PHONE_CODE_INVALID"), (_, "EMAIL_CODE_INVALID"):
                self = .invalidCode
            case (_, "PHONE_CODE_EXPIRED"), (_, "CODE_HASH_EXPIRED"):
                self = .expiredCode
            case (_, "PASSWORD_HASH_INVALID"):
                self = .invalidPassword
            case (_, "TL_PARSING_ERROR"), (_, "TL_VERIFICATION_ERROR"):
                self = .decodingFailed
            case let (420, description) where description?.hasPrefix("FLOOD_WAIT_") == true:
                self = .floodWait
            default:
                self = .unknown
            }
        }
    }

    private struct Entry: Codable {
        let timestamp: Date
        let event: Event
        let version: String?
        let build: String?
        let datacenterId: Int?
        let engine: NetworkEngineKind?
        let failure: Failure?
    }

    private let queue = DispatchQueue(label: "LoginDiagnostics", qos: .utility)
    private let now: () -> Date
    private let maxEntries: Int
    private let retention: TimeInterval
    private var storageURL: URL?
    private var version: String?
    private var build: String?
    private var entries: [Entry] = []

    init(now: @escaping () -> Date = Date.init, maxEntries: Int = 120, retention: TimeInterval = 24 * 60 * 60) {
        self.now = now
        self.maxEntries = maxEntries
        self.retention = retention
    }

    /// Configure only in the main app, before opening its accounts.
    public func configure(rootPath: String, appVersion: String?, buildVersion: String?) {
        self.queue.async {
            guard self.storageURL == nil else {
                return
            }
            let url = URL(fileURLWithPath: rootPath, isDirectory: true).appendingPathComponent("login-diagnostics-v1.json")
            self.storageURL = url
            self.version = Self.versionNumber(appVersion)
            self.build = Self.versionNumber(buildVersion)
            if let data = try? Data(contentsOf: url), let entries = try? JSONDecoder().decode([Entry].self, from: data) {
                self.entries = entries
                if self.prune(at: self.now()) {
                    self.persist()
                }
            }
        }
    }

    public func record(_ event: Event, network: Network? = nil) {
        self.record(event, datacenterId: network?.datacenterId, engine: network?.engineKind)
    }

    func recordCodeCheckFailure(rpcCode: Int32, description: String?, datacenterId: Int, engine: NetworkEngineKind) {
        if rpcCode == 401, description == "SESSION_PASSWORD_NEEDED" {
            self.record(.passwordRequired, datacenterId: datacenterId, engine: engine)
        } else {
            self.record(.checkRejected, datacenterId: datacenterId, engine: engine, failure: Failure(rpcCode: rpcCode, description: description))
        }
    }

    func record(_ event: Event, datacenterId: Int?, engine: NetworkEngineKind?, failure: Failure? = nil) {
        self.queue.async {
            guard self.storageURL != nil else {
                return
            }
            let timestamp = self.now()
            let datacenterId = datacenterId.flatMap { (1 ... 255).contains($0) ? $0 : nil }
            if event == .networkAuthorizationRejected, let previous = self.entries.last, previous.event == event,
               previous.datacenterId == datacenterId, previous.engine == engine, previous.failure == failure,
               (0.0 ..< 2.0).contains(timestamp.timeIntervalSince(previous.timestamp)) {
                return
            }
            self.entries.append(Entry(timestamp: timestamp, event: event, version: self.version, build: self.build, datacenterId: datacenterId, engine: engine, failure: failure))
            let _ = self.prune(at: timestamp)
            self.persist()
        }
    }

    /// Creates a standalone text file. The caller removes its unique temporary directory after sharing.
    public func exportReport() throws -> URL? {
        let entries = self.queue.sync {
            if self.prune(at: self.now()) {
                self.persist()
            }
            return self.entries
        }
        guard !entries.isEmpty else {
            return nil
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var lines = ["RayGram Login Diagnostics v1 (UTC)"]
        for entry in entries {
            var fields = [formatter.string(from: entry.timestamp), entry.event.rawValue]
            if let version = Self.versionNumber(entry.version) {
                fields.append("version=\(version)")
            }
            if let build = Self.versionNumber(entry.build) {
                fields.append("build=\(build)")
            }
            if let datacenterId = entry.datacenterId, (1 ... 255).contains(datacenterId) {
                fields.append("dc=\(datacenterId)")
            }
            if let engine = entry.engine {
                fields.append("engine=\(engine.rawValue)")
            }
            if let failure = entry.failure {
                fields.append("error=\(failure.rawValue)")
            }
            lines.append(fields.joined(separator: " "))
        }

        let fileManager = FileManager.default
        let directory = fileManager.temporaryDirectory.appendingPathComponent("raygram-login-diagnostics-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: false)
        let url = directory.appendingPathComponent("raygram-login-diagnostics.txt")
        do {
            try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url, options: .atomic)
            return url
        } catch {
            try? fileManager.removeItem(at: directory)
            throw error
        }
    }

    private static func versionNumber(_ value: String?) -> String? {
        guard let value, !value.isEmpty, value.utf8.count <= 32,
              value.utf8.allSatisfy({ $0 == 46 || (48 ... 57).contains($0) }) else {
            return nil
        }
        return value
    }

    private func prune(at timestamp: Date) -> Bool {
        let previousCount = self.entries.count
        let cutoff = timestamp.addingTimeInterval(-self.retention)
        self.entries.removeAll(where: { $0.timestamp < cutoff || $0.timestamp > timestamp })
        if self.entries.count > self.maxEntries {
            self.entries.removeFirst(self.entries.count - self.maxEntries)
        }
        return self.entries.count != previousCount
    }

    private func persist() {
        guard let storageURL = self.storageURL else {
            return
        }
        if self.entries.isEmpty {
            try? FileManager.default.removeItem(at: storageURL)
        } else if let data = try? JSONEncoder().encode(self.entries) {
            try? data.write(to: storageURL, options: .atomic)
        }
    }
}

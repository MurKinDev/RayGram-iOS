import Foundation
import CryptoKit
import RayContracts

/// No-progress guard: a repeat counts only when the signature and the result are unchanged.
/// Three identical observations stop the turn. The deeper levels (5 identical, 8 failures) are kept
/// as hard stops for callers that want them; the runner stops on the first signal.
public final class RayLoopGuard: @unchecked Sendable {
    public struct Configuration: Sendable {
        public let identicalObservationLimit: Int
        public let hardIdenticalLimit: Int
        public let failureLimit: Int

        public init(identicalObservationLimit: Int = 3, hardIdenticalLimit: Int = 5, failureLimit: Int = 8) {
            self.identicalObservationLimit = identicalObservationLimit
            self.hardIdenticalLimit = hardIdenticalLimit
            self.failureLimit = failureLimit
        }

        public static let `default` = Configuration()
    }

    private struct Entry {
        var resultDigest: String
        var streak: Int
        var failures: Int
    }

    private let configuration: Configuration
    private var entries: [String: Entry] = [:]
    private let lock = NSLock()

    public init(configuration: Configuration = .default) {
        self.configuration = configuration
    }

    public func reset() {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.entries.removeAll()
    }

    /// Returns true when the runner must stop the turn.
    public func observe(signature: String, result: String, failed: Bool) -> Bool {
        let digest = RayDigest.sha256(result)
        self.lock.lock()
        defer { self.lock.unlock() }
        let previous = self.entries[signature]
        var entry: Entry
        if let previous, previous.resultDigest == digest {
            entry = Entry(resultDigest: digest, streak: previous.streak + 1, failures: previous.failures + (failed ? 1 : 0))
        } else {
            entry = Entry(resultDigest: digest, streak: 1, failures: failed ? (previous?.failures ?? 0) + 1 : 0)
        }
        self.entries[signature] = entry
        return entry.streak >= self.configuration.identicalObservationLimit || entry.failures >= self.configuration.failureLimit
    }
}

public enum RayDigest {
    public static func sha256(_ string: String) -> String {
        return SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Stable identity of a tool call: name plus canonical JSON of the arguments. Used only for
    /// no-progress detection and in-batch duplicate reuse, never as an effect key.
    public static func toolSignature(name: String, arguments: RayJSONValue) -> String {
        return self.sha256(name + ":" + arguments.encodedString())
    }
}

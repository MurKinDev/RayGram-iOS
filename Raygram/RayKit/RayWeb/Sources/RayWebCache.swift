import Foundation

/// TTL memo + single-flight coalescer for web results. Only successful responses are cached;
/// concurrent identical calls share one in-flight request.
public actor RayWebResultCache {
    private struct Entry {
        let expiresAt: TimeInterval
        let value: String
    }

    private var store: [String: Entry] = [:]
    private var inflight: [String: Task<String, Error>] = [:]
    private let ttlMilliseconds: Int
    private let now: @Sendable () -> Date

    public init(ttlMilliseconds: Int = 20 * 60 * 1000, now: @escaping @Sendable () -> Date = { Date() }) {
        self.ttlMilliseconds = ttlMilliseconds
        self.now = now
    }

    /// Returns the cached value or runs `produce` once for concurrent identical keys. Errors
    /// propagate without being cached.
    public func wrap(key: String, produce: @escaping @Sendable () async throws -> String) async throws -> String {
        if let cached = self.lookupLocked(key) {
            return cached
        }
        if let existing = self.inflight[key] {
            return try await existing.value
        }
        let task = Task { try await produce() }
        self.inflight[key] = task
        do {
            let value = try await task.value
            self.inflight[key] = nil
            self.store[key] = Entry(expiresAt: self.now().timeIntervalSince1970 + Double(self.ttlMilliseconds) / 1000.0, value: value)
            return value
        } catch {
            self.inflight[key] = nil
            throw error
        }
    }

    public func lookup(key: String) -> String? {
        return self.lookupLocked(key)
    }

    public func clear() {
        self.store.removeAll()
        for task in self.inflight.values {
            task.cancel()
        }
        self.inflight.removeAll()
    }

    private func lookupLocked(_ key: String) -> String? {
        guard let entry = self.store[key] else { return nil }
        if self.now().timeIntervalSince1970 >= entry.expiresAt {
            self.store[key] = nil
            return nil
        }
        return entry.value
    }

    /// Buckets result limits so near-identical requests share one cache entry.
    public static func bucketLimit(_ limit: Int) -> Int {
        for bucket in [1, 3, 5, 8, 10] {
            if limit <= bucket {
                return bucket
            }
        }
        return limit
    }
}

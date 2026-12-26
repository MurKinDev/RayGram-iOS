import Foundation
import Darwin

/// Public-internet and privacy checks applied before the web tools touch the network. The rules
/// follow the Ray-v3 / Ray safety layer: no private or link-local addresses, no local hostnames,
/// no credentials in query strings and no blocklisted sites.
public struct RayWebRequestSafety: Equatable, Sendable {
    public var blocklist: [String]
    public var rejectSecretQuery: Bool
    public var requirePublicHost: Bool

    public init(blocklist: [String] = [], rejectSecretQuery: Bool = false, requirePublicHost: Bool = false) {
        self.blocklist = blocklist
        self.rejectSecretQuery = rejectSecretQuery
        self.requirePublicHost = requirePublicHost
    }

    public static let none = RayWebRequestSafety()
}

public enum RayWebURLVerdict: Equatable, Sendable {
    case allowed
    case blocked(String)

    public var isAllowed: Bool {
        if case .allowed = self { return true }
        return false
    }

    public var reason: String? {
        if case let .blocked(reason) = self { return reason }
        return nil
    }
}

/// DNS lookup seam. Production uses the system resolver; host tests inject deterministic answers.
public struct RayWebResolver: Sendable {
    public let lookup: @Sendable (String) async -> [String]

    public init(lookup: @escaping @Sendable (String) async -> [String]) {
        self.lookup = lookup
    }

    public static let system = RayWebResolver { host in
        return await RayWebSafety.systemResolve(host)
    }
}

public enum RayWebSafety {
    public static func sanitizeURL(_ raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty else {
            return nil
        }
        return url
    }

    public static func urlCarriesSecrets(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let items = components.queryItems else {
            return false
        }
        for item in items where self.isSecretParameter(item.name) {
            return true
        }
        return false
    }

    public static func isBlocklisted(_ url: URL, blocklist: [String]) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host, !host.isEmpty else {
            return false
        }
        let hostname = self.normalizedHost(host)
        for rawRule in blocklist {
            let rule = Self.normalizedBlocklistRule(rawRule)
            guard !rule.isEmpty else { continue }
            if hostname == rule || hostname.hasSuffix("." + rule) {
                return true
            }
        }
        return false
    }

    public static func isSafePublicURL(
        _ url: URL,
        blocklist: [String] = [],
        resolver: RayWebResolver = .system
    ) async -> RayWebURLVerdict {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let rawHost = components.host, !rawHost.isEmpty else {
            return .blocked("only http(s) URLs are fetchable")
        }
        if components.user != nil || components.password != nil {
            return .blocked("blocked: URL carries credentials")
        }
        if !blocklist.isEmpty && self.isBlocklisted(url, blocklist: blocklist) {
            return .blocked("blocked: host is on the website blocklist")
        }

        let hostname = self.normalizedHost(rawHost)
        if hostname.contains("%") {
            return .blocked("blocked: URL targets an invalid network address")
        }
        if self.isLocalHostname(hostname) {
            return .blocked("blocked: local/internal hostname")
        }

        let addresses: [String]
        if self.parseIP(hostname) != nil {
            addresses = [hostname]
        } else if !hostname.contains(".") {
            addresses = []
        } else {
            addresses = await resolver.lookup(hostname)
        }
        guard !addresses.isEmpty else {
            return .blocked("blocked: hostname does not resolve")
        }

        for address in addresses {
            guard let parsed = self.parseIP(address) else {
                return .blocked("blocked: URL targets an invalid network address")
            }
            guard self.isPublicAddress(parsed) else {
                return .blocked("blocked: URL targets a private or internal network address")
            }
        }
        return .allowed
    }

    static func validateForRequest(
        _ url: URL,
        safety: RayWebRequestSafety?,
        resolver: RayWebResolver = .system
    ) async throws {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else {
            throw RayWebError.blocked("blocked: invalid or non-http(s) url")
        }
        if components.user != nil || components.password != nil {
            throw RayWebError.blocked("blocked: URL carries credentials")
        }
        guard let safety else { return }
        if safety.rejectSecretQuery && self.urlCarriesSecrets(url) {
            throw RayWebError.blocked("blocked: url carries credentials in its query string")
        }
        if !safety.blocklist.isEmpty && self.isBlocklisted(url, blocklist: safety.blocklist) {
            throw RayWebError.blocked("blocked: host is on the website blocklist")
        }
        if safety.requirePublicHost {
            let verdict = await self.isSafePublicURL(url, blocklist: safety.blocklist, resolver: resolver)
            if case let .blocked(reason) = verdict {
                throw RayWebError.blocked(reason)
            }
        }
    }

    // MARK: - Hostnames and parameters

    private static func isSecretParameter(_ name: String) -> Bool {
        let pattern = "^(api[-_]?key|apikey|token|access[-_]?token|auth|authorization|secret|password|passwd|pwd|sig(nature)?|credential[s]?|session[-_]?id)$"
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return false
        }
        let range = NSRange(name.startIndex..., in: name)
        return regex.firstMatch(in: name, options: [], range: range) != nil
    }

    private static func normalizedHost(_ host: String) -> String {
        var value = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("[") && value.hasSuffix("]") && value.count >= 2 {
            value.removeFirst()
            value.removeLast()
        }
        while value.hasSuffix(".") {
            value.removeLast()
        }
        return value
    }

    private static func normalizedBlocklistRule(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if value.hasPrefix("http://") {
            value.removeFirst(7)
        } else if value.hasPrefix("https://") {
            value.removeFirst(8)
        }
        if let slash = value.firstIndex(of: "/") {
            value = String(value[..<slash])
        }
        if value.hasPrefix("*.") {
            value.removeFirst(2)
        }
        while value.hasSuffix(".") {
            value.removeLast()
        }
        return value
    }

    private static func isLocalHostname(_ hostname: String) -> Bool {
        let blockedExact: Set<String> = [
            "localhost", "localhost.localdomain", "ip6-localhost", "ip6-loopback",
            "metadata", "metadata.google", "metadata.google.internal",
            "instance-data", "instance-data.ec2.internal"
        ]
        if blockedExact.contains(hostname) {
            return true
        }
        let blockedSuffixes = [".localhost", ".local", ".internal", ".localdomain", ".home.arpa", ".onion"]
        return blockedSuffixes.contains { hostname.hasSuffix($0) }
    }

    // MARK: - IP classification

    private struct ParsedIP {
        let family: Int
        let bytes: [UInt8]
    }

    private enum IPClass: Equatable {
        case allowed
        case blocked
    }

    private static func parseIP(_ raw: String) -> ParsedIP? {
        let text = self.normalizedHost(raw)
        guard !text.isEmpty else { return nil }
        if let v4 = self.parseIPv4(text) {
            return ParsedIP(family: 4, bytes: v4)
        }
        if let v6 = self.parseIPv6(text) {
            return ParsedIP(family: 6, bytes: v6)
        }
        return nil
    }

    private static func parseIPv4(_ text: String) -> [UInt8]? {
        let pieces = text.components(separatedBy: ".")
        guard pieces.count == 4 else { return nil }
        var octets: [UInt8] = []
        for piece in pieces {
            guard !piece.isEmpty, piece.count <= 3,
                  piece.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }),
                  let value = Int(piece), (0 ... 255).contains(value) else {
                return nil
            }
            octets.append(UInt8(value))
        }
        return octets
    }

    private static func parseIPv6(_ text: String) -> [UInt8]? {
        guard !text.contains("%") else { return nil }
        let halves = text.components(separatedBy: "::")
        guard halves.count <= 2 else { return nil }

        func parsePart(_ part: String) -> [UInt16]? {
            if part.isEmpty { return [] }
            let pieces = part.components(separatedBy: ":")
            var groups: [UInt16] = []
            for (index, piece) in pieces.enumerated() {
                guard !piece.isEmpty else { return nil }
                if piece.contains(".") {
                    guard index == pieces.count - 1, let octets = RayWebSafety.parseIPv4(piece) else { return nil }
                    groups.append((UInt16(octets[0]) << 8) | UInt16(octets[1]))
                    groups.append((UInt16(octets[2]) << 8) | UInt16(octets[3]))
                } else {
                    let isHex = piece.unicodeScalars.allSatisfy { scalar in
                        let value = scalar.value
                        return (48 ... 57).contains(value) || (65 ... 70).contains(value) || (97 ... 102).contains(value)
                    }
                    guard piece.count <= 4, isHex, let value = UInt16(piece, radix: 16) else { return nil }
                    groups.append(value)
                }
            }
            return groups
        }

        guard let head = parsePart(halves[0]) else { return nil }
        let groups: [UInt16]
        if halves.count == 1 {
            guard head.count == 8 else { return nil }
            groups = head
        } else {
            guard let tail = parsePart(halves[1]) else { return nil }
            let missing = 8 - head.count - tail.count
            guard missing >= 1 else { return nil }
            groups = head + Array(repeating: 0, count: missing) + tail
        }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(16)
        for group in groups {
            bytes.append(UInt8((group >> 8) & 0xff))
            bytes.append(UInt8(group & 0xff))
        }
        return bytes
    }

    private static func isPublicAddress(_ parsed: ParsedIP) -> Bool {
        if parsed.family == 4 {
            return self.classifyIPv4(parsed.bytes) == .allowed
        }
        return self.classifyIPv6(parsed.bytes) == .allowed
    }

    private static func classifyIPv4(_ bytes: [UInt8]) -> IPClass {
        guard bytes.count == 4 else { return .blocked }
        let a = bytes[0]
        let b = bytes[1]
        let c = bytes[2]
        if a == 169 && b == 254 && c == 169 && bytes[3] == 254 { return .blocked }
        if a == 127 || a == 10 || a == 0 { return .blocked }
        if a == 172 && b >= 16 && b <= 31 { return .blocked }
        if a == 192 && b == 168 { return .blocked }
        if a == 100 && b >= 64 && b <= 127 { return .blocked }
        if a == 169 && b == 254 { return .blocked }
        if a == 192 && b == 0 && c == 0 { return .blocked }
        if a == 192 && b == 0 && c == 2 { return .blocked }
        if a == 198 && (b == 18 || b == 19) { return .blocked }
        if a == 198 && b == 51 && c == 100 { return .blocked }
        if a == 203 && b == 0 && c == 113 { return .blocked }
        if a >= 224 { return .blocked }
        return .allowed
    }

    private static func classifyIPv6(_ bytes: [UInt8]) -> IPClass {
        guard bytes.count == 16 else { return .blocked }
        let allZero = bytes.allSatisfy { $0 == 0 }
        if allZero { return .blocked }
        if bytes[0 ..< 15].allSatisfy({ $0 == 0 }) && bytes[15] == 1 { return .blocked }
        let first = bytes[0]
        let second = bytes[1]
        if (first & 0xfe) == 0xfc { return .blocked }
        if first == 0xfe && (second & 0xc0) == 0x80 { return .blocked }
        if first == 0xff { return .blocked }
        // IPv4-mapped / IPv4-compatible / NAT64 forms are refused rather than unwrapped.
        if bytes[0 ..< 10].allSatisfy({ $0 == 0 }) && bytes[10] == 0xff && bytes[11] == 0xff { return .blocked }
        if bytes[0 ..< 8].allSatisfy({ $0 == 0 }) && bytes[8] == 0xff && bytes[9] == 0xff { return .blocked }
        if bytes[0 ..< 12].allSatisfy({ $0 == 0 }) { return .blocked }
        if first == 0x00 && second == 0x64 && bytes[2] == 0xff && bytes[3] == 0x9b { return .blocked }
        if first == 0x20 && second == 0x01 && bytes[2] == 0x0d && bytes[3] == 0xb8 { return .blocked }
        return .allowed
    }

    // MARK: - System DNS

    static func systemResolve(_ host: String) async -> [String] {
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                var hints = addrinfo()
                hints.ai_family = AF_UNSPEC
                hints.ai_socktype = SOCK_STREAM
                var result: UnsafeMutablePointer<addrinfo>?
                let status = host.withCString { pointer in
                    getaddrinfo(pointer, nil, &hints, &result)
                }
                guard status == 0, let head = result else {
                    continuation.resume(returning: [])
                    return
                }
                defer { freeaddrinfo(head) }
                var addresses: [String] = []
                var seen = Set<String>()
                var current: UnsafeMutablePointer<addrinfo>? = head
                while let info = current {
                    if let address = info.pointee.ai_addr {
                        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                        let addressStatus = buffer.withUnsafeMutableBufferPointer { pointer -> Int32 in
                            guard let base = pointer.baseAddress else { return -1 }
                            return getnameinfo(
                                UnsafePointer<sockaddr>(address), info.pointee.ai_addrlen, base, socklen_t(pointer.count),
                                nil, 0, NI_NUMERICHOST
                            )
                        }
                        if addressStatus == 0 {
                            let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
                            let text = String(decoding: bytes, as: UTF8.self)
                            if !text.isEmpty && seen.insert(text).inserted {
                                addresses.append(text)
                            }
                        }
                    }
                    current = info.pointee.ai_next
                }
                continuation.resume(returning: addresses.sorted())
            }
        }
    }
}

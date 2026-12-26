import Foundation
import RayContracts

/// Incremental Server-Sent Events decoder. Bytes may be split at any boundary, including inside a
/// multi-byte UTF-8 sequence: lines are split on 0x0A first (a byte that can not occur inside a
/// UTF-8 sequence), then each complete line is decoded. No replacement characters are produced.
public struct RaySSEDecoder {
    private var buffer = Data()
    private let maximumLineBytes: Int

    public init(maximumLineBytes: Int = 1_048_576) {
        self.maximumLineBytes = maximumLineBytes
    }

    public mutating func append(_ data: Data) throws -> [String] {
        self.buffer.append(data)
        var lines: [String] = []
        while let newlineIndex = self.buffer.firstIndex(of: 0x0A) {
            let lineData = self.buffer[self.buffer.startIndex ..< newlineIndex]
            self.buffer.removeSubrange(self.buffer.startIndex ... newlineIndex)
            guard lineData.count <= self.maximumLineBytes else {
                throw RayProviderFailure(kind: .invalidResponse, detail: "sse line too long")
            }
            var bytes = Data(lineData)
            if bytes.last == 0x0D {
                bytes.removeLast()
            }
            lines.append(String(decoding: bytes, as: UTF8.self))
        }
        guard self.buffer.count <= self.maximumLineBytes else {
            throw RayProviderFailure(kind: .invalidResponse, detail: "sse buffer too long")
        }
        return lines
    }

    /// The payload of a `data:` line, or nil for comments and empty lines.
    public static func payload(of line: String) -> String? {
        if line.isEmpty {
            return nil
        }
        if line.hasPrefix(":") {
            return nil
        }
        guard line.hasPrefix("data:") else {
            return nil
        }
        var value = String(line.dropFirst(5))
        if value.hasPrefix(" ") {
            value.removeFirst()
        }
        return value
    }
}

/// Accumulates streamed tool calls by index. Fragments of one call are concatenated; a call is
/// emitted only when its arguments parse as a complete JSON object.
public struct RayToolCallAccumulator {
    private struct Partial {
        var id: String?
        var name: String?
        var arguments: String = ""
        var sawAnyFragment: Bool = false
    }

    private var partials: [Int: Partial] = [:]
    private var totalBytes = 0

    public init() {}

    /// Returns false when the accumulated fragments exceed the buffer limit.
    @discardableResult
    public mutating func append(index: Int, id: String?, name: String?, arguments: String?) -> Bool {
        var partial = self.partials[index] ?? Partial()
        if let id, !id.isEmpty {
            partial.id = id
        }
        if let name, !name.isEmpty {
            partial.name = name
        }
        if let arguments, !arguments.isEmpty {
            partial.arguments += arguments
            partial.sawAnyFragment = true
            self.totalBytes += arguments.utf8.count
        }
        self.partials[index] = partial
        return self.totalBytes <= 1_048_576
    }

    public var hasAny: Bool {
        return !self.partials.isEmpty
    }

    public func finish() throws -> [RayToolCall] {
        var calls: [RayToolCall] = []
        for index in self.partials.keys.sorted() {
            guard let partial = self.partials[index] else { continue }
            guard let id = partial.id, let name = partial.name else {
                throw RayProviderFailure(kind: .incompleteToolArguments, detail: "missing call id or name")
            }
            // No silent "{}" substitution: an empty or missing argument payload means the call was
            // truncated or never completed, and the tool must not run.
            guard partial.sawAnyFragment, !partial.arguments.isEmpty else {
                throw RayProviderFailure(kind: .incompleteToolArguments, detail: "missing arguments")
            }
            guard let arguments = RayJSONValue.object(fromJSONString: partial.arguments) else {
                throw RayProviderFailure(kind: .incompleteToolArguments, detail: "arguments are not complete JSON")
            }
            calls.append(RayToolCall(id: RayToolCallID(id), name: name, arguments: .object(arguments)))
        }
        return calls
    }
}

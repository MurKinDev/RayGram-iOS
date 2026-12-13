import Foundation

/// A value a setting can hold. Stored as JSON in the settings files.
public protocol RGSettingValue: Codable, Equatable {}

extension Bool: RGSettingValue {}
extension Int: RGSettingValue {}
extension Int32: RGSettingValue {}
extension Int64: RGSettingValue {}
extension Double: RGSettingValue {}
extension String: RGSettingValue {}
extension Data: RGSettingValue {}
extension Optional: RGSettingValue where Wrapped: RGSettingValue {}
extension Array: RGSettingValue where Element: RGSettingValue {}
extension Dictionary: RGSettingValue where Key == String, Value: RGSettingValue {}
extension Set: RGSettingValue where Element: RGSettingValue {}
extension RGAccountID: RGSettingValue {}
extension RGPeerKey: RGSettingValue {}
extension RGMessageKey: RGSettingValue {}

/// JSON fragments of single values. Top-level fragments (`true`, `"text"`, `12`) are supported by
/// Foundation's coders since iOS 13.
enum RGSettingCodec {
    static func encode<Value: Encodable>(_ value: Value) -> Data? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(value)
    }

    static func decode<Value: Decodable>(_ type: Value.Type, from data: Data) -> Value? {
        return try? JSONDecoder().decode(type, from: data)
    }

    /// Compact JSON of an already parsed object (from `JSONSerialization`).
    static func fragment(fromJSONObject object: Any) -> Data? {
        if object is NSNull {
            return Data("null".utf8)
        }
        guard object is NSNumber || object is NSString || object is NSArray || object is NSDictionary else {
            return nil
        }
        return try? JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed, .sortedKeys])
    }

    static func text(_ fragment: Data?) -> String {
        guard let fragment = fragment else {
            return "null"
        }
        return String(decoding: fragment, as: UTF8.self)
    }

    /// `"key"` with JSON escaping, for writing objects by hand from stored fragments.
    static func encodedKey(_ key: String) -> Data? {
        return RGSettingCodec.encode(key)
    }

    /// `{"a":<fragment>,"b":<fragment>}` with sorted keys, one entry per line.
    static func object(_ values: [String: Data]) -> Data {
        var result = Data()
        result.append(UInt8(ascii: "{"))
        var isFirst = true
        for key in values.keys.sorted() {
            guard let fragment = values[key], let encodedKey = RGSettingCodec.encodedKey(key) else {
                continue
            }
            if !isFirst {
                result.append(UInt8(ascii: ","))
            }
            isFirst = false
            result.append(UInt8(ascii: "\n"))
            result.append(encodedKey)
            result.append(UInt8(ascii: ":"))
            result.append(fragment)
        }
        if !isFirst {
            result.append(UInt8(ascii: "\n"))
        }
        result.append(UInt8(ascii: "}"))
        return result
    }

    /// Parses `{"key": <any JSON>}` into fragments; nil when the data is not a JSON object.
    static func fragments(ofObject object: Any?) -> [String: Data]? {
        guard let dictionary = object as? [String: Any] else {
            return nil
        }
        var result: [String: Data] = [:]
        for (key, value) in dictionary {
            if let fragment = RGSettingCodec.fragment(fromJSONObject: value) {
                result[key] = fragment
            }
        }
        return result
    }
}

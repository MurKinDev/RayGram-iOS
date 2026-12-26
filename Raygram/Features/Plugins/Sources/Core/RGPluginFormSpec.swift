import Foundation

/// Generic declarative form passed to the native sheet. Plugins own validation
/// meaning and network calls; the host only collects typed values from the user.
struct RGPluginFormFieldSpec: Equatable {
    enum Kind: Equatable {
        case text
        case secure
        case multiline
        case toggle
        case select([String])
    }

    let key: String
    let label: String
    let placeholder: String
    let kind: Kind
    let defaultValue: RGJSONValue
    let required: Bool
    let maxLength: Int
}

struct RGPluginFormSpec: Equatable {
    static let maxFields = 12

    let title: String
    let message: String
    let confirmText: String
    let cancelText: String
    let fields: [RGPluginFormFieldSpec]

    static func parse(_ value: RGJSONValue?) throws -> RGPluginFormSpec {
        guard let value, case let .object(options) = value else { throw Error.invalid }
        func optionalString(_ key: String, limit: Int) throws -> String {
            guard let raw = options[key], raw != .null else { return "" }
            guard let value = raw.stringValue, value.utf16.count <= limit else { throw Error.invalid }
            return value
        }
        let title = try optionalString("title", limit: 120)
        let message = try optionalString("message", limit: 1024)
        let confirmText = try optionalString("confirmText", limit: 80)
        let cancelText = try optionalString("cancelText", limit: 80)
        guard case let .array(rawFields)? = options["fields"],
              (1 ... Self.maxFields).contains(rawFields.count) else { throw Error.invalid }
        var keys = Set<String>()
        var fields: [RGPluginFormFieldSpec] = []
        for rawField in rawFields {
            guard case let .object(field) = rawField,
                  let key = field["key"]?.stringValue, (1 ... 64).contains(key.utf8.count),
                  key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == ".") }),
                  keys.insert(key).inserted,
                  let label = field["label"]?.stringValue, !label.isEmpty, label.utf16.count <= 120,
                  let type = field["type"]?.stringValue else { throw Error.invalid }
            var placeholder = ""
            if let raw = field["placeholder"], raw != .null {
                guard let value = raw.stringValue, value.utf16.count <= 120 else { throw Error.invalid }
                placeholder = value
            }
            var required = false
            if let raw = field["required"], raw != .null {
                guard let value = raw.boolValue else { throw Error.invalid }
                required = value
            }
            var maxLength = 4096
            if let raw = field["maxLength"], raw != .null {
                guard let value = raw.intValue, (1 ... 16_384).contains(value) else { throw Error.invalid }
                maxLength = value
            }
            let kind: RGPluginFormFieldSpec.Kind
            let defaultValue: RGJSONValue
            switch type {
            case "text", "secure", "multiline":
                kind = type == "secure" ? .secure : (type == "multiline" ? .multiline : .text)
                let value = field["defaultValue"]
                if let value, value != .null {
                    guard let string = value.stringValue, string.utf16.count <= maxLength else { throw Error.invalid }
                    defaultValue = .string(string)
                } else {
                    defaultValue = .string("")
                }
            case "switch":
                kind = .toggle
                let value = field["defaultValue"]
                if let value, value != .null {
                    guard let bool = value.boolValue else { throw Error.invalid }
                    defaultValue = .bool(bool)
                } else {
                    defaultValue = .bool(false)
                }
            case "select":
                guard case let .array(rawItems)? = field["items"], (1 ... 64).contains(rawItems.count) else { throw Error.invalid }
                let items = try rawItems.map { item -> String in
                    guard let string = item.stringValue, !string.isEmpty, string.utf16.count <= 100 else { throw Error.invalid }
                    return string
                }
                let defaultIndex: Int
                if let raw = field["defaultValue"], raw != .null {
                    guard let index = raw.intValue, (0 ..< items.count).contains(index) else { throw Error.invalid }
                    defaultIndex = index
                } else {
                    defaultIndex = 0
                }
                kind = .select(items)
                defaultValue = .number(Double(defaultIndex))
            default:
                throw Error.invalid
            }
            fields.append(RGPluginFormFieldSpec(key: key, label: label, placeholder: placeholder, kind: kind, defaultValue: defaultValue, required: required, maxLength: maxLength))
        }
        return RGPluginFormSpec(title: title, message: message, confirmText: confirmText, cancelText: cancelText, fields: fields)
    }

    enum Error: Swift.Error {
        case invalid
    }
}

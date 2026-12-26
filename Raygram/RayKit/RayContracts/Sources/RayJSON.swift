import Foundation

/// A JSON value that preserves integers exactly (Int64) and keeps objects and arrays ordered where
/// order matters. Used for tool arguments and provider payloads.
public enum RayJSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case int(Int64)
    case double(Double)
    case string(String)
    case array([RayJSONValue])
    case object([String: RayJSONValue])
}

extension RayJSONValue: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Int64.self) {
            self = .int(value)
        } else if let value = try? container.decode(Double.self) {
            self = .double(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([RayJSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: RayJSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null:
            try container.encodeNil()
        case let .bool(value):
            try container.encode(value)
        case let .int(value):
            try container.encode(value)
        case let .double(value):
            try container.encode(value)
        case let .string(value):
            try container.encode(value)
        case let .array(value):
            try container.encode(value)
        case let .object(value):
            try container.encode(value)
        }
    }
}

extension RayJSONValue {
    public var stringValue: String? {
        if case let .string(value) = self { return value }
        return nil
    }

    public var intValue: Int64? {
        switch self {
        case let .int(value): return value
        case let .double(value): return Int64(exactly: value)
        default: return nil
        }
    }

    public var doubleValue: Double? {
        switch self {
        case let .int(value): return Double(value)
        case let .double(value): return value
        default: return nil
        }
    }

    public var boolValue: Bool? {
        if case let .bool(value) = self { return value }
        return nil
    }

    public var objectValue: [String: RayJSONValue]? {
        if case let .object(value) = self { return value }
        return nil
    }

    public var arrayValue: [RayJSONValue]? {
        if case let .array(value) = self { return value }
        return nil
    }

    /// Decodes a JSON object from a string and requires an object at the top level.
    public static func object(fromJSONString string: String) -> [String: RayJSONValue]? {
        guard let data = string.data(using: .utf8) else { return nil }
        guard let value = try? JSONDecoder().decode(RayJSONValue.self, from: data) else { return nil }
        return value.objectValue
    }

    public func encodedString() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(self), let string = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return string
    }
}

// MARK: - Tool schemas

public enum RayToolParameterType: String, Codable, Sendable {
    case string
    case number
    case integer
    case boolean
    case object
    case array
}

public struct RayToolParameter: Codable, Equatable, Sendable {
    public let name: String
    public let type: RayToolParameterType
    public let description: String
    public let required: Bool
    public let itemType: RayToolParameterType?

    public init(name: String, type: RayToolParameterType, description: String, required: Bool, itemType: RayToolParameterType? = nil) {
        self.name = name
        self.type = type
        self.description = description
        self.required = required
        self.itemType = itemType
    }
}

public struct RayToolSchema: Codable, Equatable, Sendable {
    public let parameters: [RayToolParameter]

    public init(parameters: [RayToolParameter]) {
        self.parameters = parameters
    }

    public var jsonSchema: RayJSONValue {
        var properties: [String: RayJSONValue] = [:]
        var required: [RayJSONValue] = []
        for parameter in self.parameters {
            var property: [String: RayJSONValue] = [
                "type": .string(parameter.type.rawValue),
                "description": .string(parameter.description)
            ]
            if parameter.type == .array, let itemType = parameter.itemType {
                property["items"] = .object(["type": .string(itemType.rawValue)])
            }
            properties[parameter.name] = .object(property)
            if parameter.required {
                required.append(.string(parameter.name))
            }
        }
        return .object([
            "type": .string("object"),
            "properties": .object(properties),
            "required": .array(required),
            "additionalProperties": .bool(false)
        ])
    }

    /// Strict validation for tool arguments: required fields, no unknown fields, no coercions that
    /// change meaning.
    public func validate(_ value: RayJSONValue) -> Result<[String: RayJSONValue], RayToolArgumentError> {
        guard let object = value.objectValue else {
            return .failure(.notAnObject)
        }
        let known = Set(self.parameters.map(\.name))
        for key in object.keys where !known.contains(key) {
            return .failure(.unknownParameter(key))
        }
        for parameter in self.parameters {
            guard let field = object[parameter.name] else {
                if parameter.required {
                    return .failure(.missingParameter(parameter.name))
                }
                continue
            }
            guard Self.matches(field, type: parameter.type) else { return .failure(.wrongType(parameter.name)) }
            if let items = field.arrayValue, let itemType = parameter.itemType,
               !items.allSatisfy({ Self.matches($0, type: itemType) }) {
                return .failure(.wrongType(parameter.name))
            }
        }
        return .success(object)
    }

    private static func matches(_ value: RayJSONValue, type: RayToolParameterType) -> Bool {
        switch type {
        case .string: return value.stringValue != nil
        case .integer: return value.intValue != nil
        case .number: return value.doubleValue != nil
        case .boolean: return value.boolValue != nil
        case .object: return value.objectValue != nil
        case .array: return value.arrayValue != nil
        }
    }
}

public enum RayToolArgumentError: Error, Equatable, Sendable {
    case notAnObject
    case missingParameter(String)
    case unknownParameter(String)
    case wrongType(String)

    public var localizedDescription: String {
        switch self {
        case .notAnObject:
            return "arguments must be a JSON object"
        case let .missingParameter(name):
            return "missing parameter: \(name)"
        case let .unknownParameter(name):
            return "unknown parameter: \(name)"
        case let .wrongType(name):
            return "wrong type for parameter: \(name)"
        }
    }
}

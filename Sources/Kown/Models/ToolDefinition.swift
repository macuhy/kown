import Foundation

/// 递归 JSON Schema / JSON 值表达，用于无损保留 MCP 工具的嵌套 `object` / `array` / `enum` / `required` 等结构。
indirect enum JSONSchemaValue: Codable, Hashable, Sendable {
    case string(String)
    case integer(Int)
    case number(Double)
    case bool(Bool)
    case null
    case array([JSONSchemaValue])
    case object([String: JSONSchemaValue])

    init?(any value: Any) {
        if value is NSNull {
            self = .null
        } else if let b = value as? Bool {
            self = .bool(b)
        } else if let n = value as? NSNumber {
            // Objective-C bridged booleans come through CFBoolean; distinguish them from numbers.
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                self = .bool(n.boolValue)
            } else if n.doubleValue.rounded() == n.doubleValue,
                      let i = Int(exactly: n.int64Value),
                      String(describing: n).contains(".") == false {
                self = .integer(i)
            } else {
                self = .number(n.doubleValue)
            }
        } else if let i = value as? Int {
            self = .integer(i)
        } else if let d = value as? Double {
            self = .number(d)
        } else if let s = value as? String {
            self = .string(s)
        } else if let arr = value as? [Any] {
            self = .array(arr.compactMap { JSONSchemaValue(any: $0) })
        } else if let dict = value as? [String: Any] {
            var mapped: [String: JSONSchemaValue] = [:]
            mapped.reserveCapacity(dict.count)
            for (k, v) in dict {
                if let converted = JSONSchemaValue(any: v) {
                    mapped[k] = converted
                }
            }
            self = .object(mapped)
        } else {
            return nil
        }
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let b = try? container.decode(Bool.self) {
            self = .bool(b)
        } else if let i = try? container.decode(Int.self) {
            self = .integer(i)
        } else if let d = try? container.decode(Double.self) {
            self = .number(d)
        } else if let s = try? container.decode(String.self) {
            self = .string(s)
        } else if let arr = try? container.decode([JSONSchemaValue].self) {
            self = .array(arr)
        } else if let dict = try? container.decode([String: JSONSchemaValue].self) {
            self = .object(dict)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSONSchemaValue")
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let s): try container.encode(s)
        case .integer(let i): try container.encode(i)
        case .number(let d): try container.encode(d)
        case .bool(let b): try container.encode(b)
        case .null: try container.encodeNil()
        case .array(let arr): try container.encode(arr)
        case .object(let dict): try container.encode(dict)
        }
    }

    func toFoundationObject() -> Any {
        switch self {
        case .string(let s): return s
        case .integer(let i): return i
        case .number(let d): return d
        case .bool(let b): return b
        case .null: return NSNull()
        case .array(let arr): return arr.map { $0.toFoundationObject() }
        case .object(let dict): return dict.mapValues { $0.toFoundationObject() }
        }
    }

    var stringValue: String? {
        if case .string(let s) = self { return s }
        return nil
    }

    var arrayValue: [JSONSchemaValue]? {
        if case .array(let arr) = self { return arr }
        return nil
    }

    var objectValue: [String: JSONSchemaValue]? {
        if case .object(let obj) = self { return obj }
        return nil
    }

    /// 便捷下标访问嵌套对象字段。
    subscript(key: String) -> JSONSchemaValue? {
        guard case .object(let obj) = self else { return nil }
        return obj[key]
    }
}

/// 值语义包装盒，用于在 struct `ToolParameterSchema` 中递归持有 `items` 子 Schema。
final class ToolParameterSchemaBox: Sendable, Hashable {
    let value: ToolParameterSchema

    init(_ value: ToolParameterSchema) {
        self.value = value
    }

    static func == (lhs: ToolParameterSchemaBox, rhs: ToolParameterSchemaBox) -> Bool {
        lhs.value == rhs.value
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(value)
    }
}

/// Provider-agnostic tool descriptor. 各客户端按自己的协议序列化。
struct LLMTool: Sendable, Hashable {
    let name: String
    let description: String
    let parameters: ToolParameters
}

struct ToolParameters: Sendable, Hashable {
    /// property name → schema
    let properties: [String: ToolParameterSchema]
    let required: [String]
    /// 原始完整 JSON Schema UTF-8 数据（默认 nil，保证既有三大 Client 与构造器零修改兼容）。
    let rawInputSchemaJSON: Data?
    /// 结构化递归 JSON Schema 树（默认 nil）。
    let rawInputSchema: JSONSchemaValue?

    init(
        properties: [String: ToolParameterSchema],
        required: [String],
        rawInputSchemaJSON: Data? = nil,
        rawInputSchema: JSONSchemaValue? = nil
    ) {
        self.properties = properties
        self.required = required
        self.rawInputSchemaJSON = rawInputSchemaJSON
        self.rawInputSchema = rawInputSchema
    }

    /// 返回可用于 JSONSerialization 的完整 JSON Schema 对象；存在原始递归 schema 时优先无损返回。
    func effectiveJSONSchemaObject() -> [String: Any] {
        if let rawData = rawInputSchemaJSON,
           let obj = try? JSONSerialization.jsonObject(with: rawData) as? [String: Any] {
            return obj
        }
        if let rawObj = rawInputSchema?.toFoundationObject() as? [String: Any] {
            return rawObj
        }
        var props: [String: Any] = [:]
        for (name, schema) in properties {
            props[name] = schema.toJSONSchemaObject()
        }
        return [
            "type": "object",
            "properties": props,
            "required": required
        ]
    }
}

struct ToolParameterSchema: Sendable, Hashable {
    /// 兼容旧浅层客户端的 JSON schema type: "string", "integer", "number", "boolean"
    let type: String
    let description: String
    /// 原始 JSON Schema 声明的真实类型（如 "object" / "array" / "string"），默认 nil。
    let originalType: String?
    /// 枚举候选值（`enum`），默认 nil。
    let enumValues: [String]?
    /// `array` 元素的递归 Schema，默认 nil。
    let items: ToolParameterSchemaBox?
    /// `object` 的嵌套属性 Schema，默认 nil。
    let nestedProperties: [String: ToolParameterSchema]?
    /// `object` 的嵌套 required 字段，默认 nil。
    let nestedRequired: [String]?
    /// 完整递归原始节点，默认 nil。
    let rawSchema: JSONSchemaValue?

    init(
        type: String,
        description: String,
        originalType: String? = nil,
        enumValues: [String]? = nil,
        items: ToolParameterSchema? = nil,
        nestedProperties: [String: ToolParameterSchema]? = nil,
        nestedRequired: [String]? = nil,
        rawSchema: JSONSchemaValue? = nil
    ) {
        self.type = type
        self.description = description
        self.originalType = originalType
        self.enumValues = enumValues
        self.items = items.map(ToolParameterSchemaBox.init)
        self.nestedProperties = nestedProperties
        self.nestedRequired = nestedRequired
        self.rawSchema = rawSchema
    }

    /// 真实语义类型（优先返回 `originalType`，否则回退到兼容的 `type`）。
    var resolvedType: String {
        originalType ?? type
    }

    func toJSONSchemaObject() -> [String: Any] {
        if let rawObj = rawSchema?.toFoundationObject() as? [String: Any] {
            return rawObj
        }
        var dict: [String: Any] = [
            "type": resolvedType,
            "description": description
        ]
        if let enumValues, !enumValues.isEmpty {
            dict["enum"] = enumValues
        }
        if let items {
            dict["items"] = items.value.toJSONSchemaObject()
        }
        if let nestedProperties {
            dict["properties"] = nestedProperties.mapValues { $0.toJSONSchemaObject() }
        }
        if let nestedRequired, !nestedRequired.isEmpty {
            dict["required"] = nestedRequired
        }
        return dict
    }
}

/// Model 发起的一次工具调用。
struct ToolCall: Sendable {
    let id: String
    let name: String
    /// 原始 JSON 字符串(各 provider 给的 arguments 都是 JSON);执行时再解析。
    let argumentsJSON: String
}

/// 工具执行结果,回灌给模型。
struct ToolResult: Sendable {
    let callID: String
    let name: String
    /// 给模型看的内容(已序列化字符串,通常是 JSON)。
    let content: String
    /// 给用户看的事件日志摘要,例如 "✓ 5 条结果" 或 "⚠ 搜索失败: 401"。
    let summary: String
    let isError: Bool
}

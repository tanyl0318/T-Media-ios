import Foundation

// MARK: - Transport Options
// 用于解析服务器返回的 createWebRtcTransport 数据
struct TransportOptions: Decodable {
    let id: String
    // 下面这些字段在 JSON 里是对象(Object)，但 Mediasoup-Client-Swift 需要字符串(String)
    // 所以我们在解析时，先把它们转回 String
    let iceParameters: String
    let iceCandidates: String
    let dtlsParameters: String
    
    enum CodingKeys: String, CodingKey {
        case id
        case iceParameters
        case iceCandidates
        case dtlsParameters
    }
    
    // 自定义解码逻辑：将 JSON Object 转为 JSON String
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        
        // 辅助函数：把解码出的 Any (字典/数组) 转回 String
        func decodeToString(key: CodingKeys) throws -> String {
            // 尝试解码为字典
            if let dict = try? container.decode([String: AnyCodable].self, forKey: key) {
                let data = try JSONEncoder().encode(dict)
                return String(data: data, encoding: .utf8) ?? "{}"
            }
            // 尝试解码为数组 (比如 iceCandidates)
            if let array = try? container.decode([AnyCodable].self, forKey: key) {
                let data = try JSONEncoder().encode(array)
                return String(data: data, encoding: .utf8) ?? "[]"
            }
            // 如果本身就是字符串 (有些服务器实现可能直接返回字符串)
            if let str = try? container.decode(String.self, forKey: key) {
                return str
            }
            return "{}"
        }
        
        iceParameters = try decodeToString(key: .iceParameters)
        dtlsParameters = try decodeToString(key: .dtlsParameters)
        // iceCandidates 是数组
        iceCandidates = try decodeToString(key: .iceCandidates)
    }
}

// 简单的 AnyCodable 封装，用于辅助上面的解析
struct AnyCodable: Codable {
    let value: Any
    
    init(_ value: Any) { self.value = value }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let intVal = value as? Int { try container.encode(intVal) }
        else if let doubleVal = value as? Double { try container.encode(doubleVal) }
        else if let stringVal = value as? String { try container.encode(stringVal) }
        else if let boolVal = value as? Bool { try container.encode(boolVal) }
        else if let arrayVal = value as? [Any] { try container.encode(arrayVal.map { AnyCodable($0) }) }
        else if let dictVal = value as? [String: Any] { try container.encode(dictVal.mapValues { AnyCodable($0) }) }
    }
    
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let x = try? container.decode(Int.self) { value = x }
        else if let x = try? container.decode(Double.self) { value = x }
        else if let x = try? container.decode(Bool.self) { value = x }
        else if let x = try? container.decode(String.self) { value = x }
        else if let x = try? container.decode([AnyCodable].self) { value = x.map { $0.value } }
        else if let x = try? container.decode([String: AnyCodable].self) { value = x.mapValues { $0.value } }
        else { value = "" }
    }
}

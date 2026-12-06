import Foundation

// MARK: - Loose JSON value
//
// TVBox 配置里的字段非常宽松：`searchable` 可能是 1、"1"、true，
// `ext` 可能是字符串、对象或数组。用这个枚举统一承载。

public enum JSONValue: Hashable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    public var stringValue: String? {
        switch self {
        case .string(let value): return value
        case .number(let value):
            return value == value.rounded() ? String(Int(value)) : String(value)
        case .bool(let value): return value ? "true" : "false"
        default: return nil
        }
    }

    public var intValue: Int? {
        switch self {
        case .number(let value): return Int(value)
        case .string(let value): return Int(value) ?? Double(value).map(Int.init)
        case .bool(let value): return value ? 1 : 0
        default: return nil
        }
    }

    public var boolValue: Bool? {
        switch self {
        case .bool(let value): return value
        case .number(let value): return value != 0
        case .string(let value):
            return ["1", "true", "yes", "on"].contains(value.lowercased())
        default: return nil
        }
    }

    public var objectValue: [String: JSONValue]? {
        if case .object(let value) = self { return value }
        return nil
    }

    public static func parse(_ any: Any) -> JSONValue {
        switch any {
        case let value as String: return .string(value)
        case let value as Bool: return .bool(value)
        case let value as Int: return .number(Double(value))
        case let value as Double: return .number(value)
        case let value as NSNumber:
            // NSNumber 可能是 Bool，用 CFType 判断更可靠
            if CFGetTypeID(value) == CFBooleanGetTypeID() {
                return .bool(value.boolValue)
            }
            return .number(value.doubleValue)
        case let value as [Any]: return .array(value.map(JSONValue.parse))
        case let value as [String: Any]: return .object(value.mapValues(JSONValue.parse))
        default: return .null
        }
    }
}

extension JSONValue: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "不支持的 JSON 值")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .string(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .bool(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }
}

// MARK: - 配置模型

public enum SiteKind: Int, Codable, Sendable {
    /// 苹果 CMS v10 一类的直连接口（JSON / XML），iOS 原生支持。
    case cms = 0
    /// 需要 jar 蜘蛛的类型（type 1）。
    case spiderJar = 1
    /// 需要 csp 守卫类的类型（type 3，影视仓私有）。
    case csp = 3
    /// 其它未知类型。
    case unknown = -1
}

public struct Site: Identifiable, Hashable, Sendable {
    public var key: String
    public var name: String
    public var type: Int
    public var api: String
    public var ext: JSONValue?
    public var searchable: Bool
    public var quickSearch: Bool
    public var filterable: Bool
    public var playerType: Int
    public var jar: String?

    public var id: String { key }

    public init(
        key: String,
        name: String,
        type: Int,
        api: String,
        ext: JSONValue? = nil,
        searchable: Bool = true,
        quickSearch: Bool = false,
        filterable: Bool = false,
        playerType: Int = 0,
        jar: String? = nil
    ) {
        self.key = key
        self.name = name
        self.type = type
        self.api = api
        self.ext = ext
        self.searchable = searchable
        self.quickSearch = quickSearch
        self.filterable = filterable
        self.playerType = playerType
        self.jar = jar
    }

    public var kind: SiteKind {
        switch type {
        case 0: return .cms
        case 1: return .spiderJar
        case 3: return .csp
        default: return .unknown
        }
    }

    /// 是否可能由本 App 直接驱动。
    public var isNativeSupported: Bool {
        if kind == .cms { return true }
        if kind == .spiderJar, let script = ext?.stringValue,
           script.lowercased().hasSuffix(".js") || script.lowercased().hasPrefix("js:") {
            return true
        }
        return false
    }

    public var unsupportedReason: String? {
        switch kind {
        case .cms: return nil
        case .spiderJar: return "该源依赖 Android jar 蜘蛛，iOS 无法运行"
        case .csp: return "该源依赖影视仓 csp 守卫类，iOS 无法运行"
        case .unknown: return "未知的源类型 \(type)"
        }
    }
}

public struct LiveSource: Identifiable, Hashable, Sendable {
    public var name: String
    public var type: Int
    public var url: String
    public var playerType: Int?
    public var ua: String?
    public var epg: String?
    public var ext: String?

    public var id: String { name + "|" + url }
}

public struct ParseSource: Identifiable, Hashable, Sendable {
    public var name: String
    public var type: Int
    public var url: String
    public var ext: JSONValue?

    public init(name: String, type: Int, url: String, ext: JSONValue? = nil) {
        self.name = name
        self.type = type
        self.url = url
        self.ext = ext
    }

    public var id: String { name + "|" + url }
}

public struct TVBoxConfig: Sendable {
    public var sites: [Site]
    public var lives: [LiveSource]
    public var parses: [ParseSource]
    public var flags: [String]
    public var spider: String?
    public var logo: String?
    public var wallpaper: String?
    public var ads: [String]

    public static let empty = TVBoxConfig(
        sites: [], lives: [], parses: [], flags: [],
        spider: nil, logo: nil, wallpaper: nil, ads: []
    )
}

// MARK: - 内容模型

public struct Category: Identifiable, Hashable, Sendable {
    public var id: String
    public var name: String
    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public struct VideoSummary: Identifiable, Hashable, Codable, Sendable {
    public var vodId: String
    public var name: String
    public var pic: String?
    public var remarks: String?
    public var year: String?
    public var area: String?
    public var typeName: String?
    public var siteKey: String?
    public var siteName: String?

    public var id: String { (siteKey ?? "") + "|" + vodId }

    public init(
        vodId: String,
        name: String,
        pic: String? = nil,
        remarks: String? = nil,
        year: String? = nil,
        area: String? = nil,
        typeName: String? = nil,
        siteKey: String? = nil,
        siteName: String? = nil
    ) {
        self.vodId = vodId
        self.name = name
        self.pic = pic
        self.remarks = remarks
        self.year = year
        self.area = area
        self.typeName = typeName
        self.siteKey = siteKey
        self.siteName = siteName
    }

    public var displaySubtitle: String {
        [remarks, year, area].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

public struct Episode: Identifiable, Hashable, Codable, Sendable {
    public var name: String
    public var url: String
    public var index: Int

    public var id: Int { index }

    public init(name: String, url: String, index: Int) {
        self.name = name
        self.url = url
        self.index = index
    }
}

public struct PlaySource: Identifiable, Hashable, Codable, Sendable {
    public var name: String
    public var episodes: [Episode]

    public var id: String { name }
}

public struct VideoDetail: Hashable, Sendable {
    public var summary: VideoSummary
    public var content: String
    public var actor: String
    public var director: String
    public var playSources: [PlaySource]
    public var parses: [ParseSource]

    public init(
        summary: VideoSummary,
        content: String = "",
        actor: String = "",
        director: String = "",
        playSources: [PlaySource] = [],
        parses: [ParseSource] = []
    ) {
        self.summary = summary
        self.content = content
        self.actor = actor
        self.director = director
        self.playSources = playSources
        self.parses = parses
    }
}

public struct PagedVideos: Hashable, Sendable {
    public var items: [VideoSummary]
    public var page: Int
    public var pageCount: Int
    public var total: Int?

    public init(items: [VideoSummary], page: Int, pageCount: Int, total: Int? = nil) {
        self.items = items
        self.page = page
        self.pageCount = pageCount
        self.total = total
    }

    public var hasMore: Bool { page < pageCount }
}

public struct PlayInfo: Hashable, Sendable {
    public var url: String
    public var headers: [String: String]
    /// 需要走网页解析时，这里是解析接口前缀。
    public var parser: String?
    public var isLive: Bool

    public init(url: String, headers: [String: String] = [:], parser: String? = nil, isLive: Bool = false) {
        self.url = url
        self.headers = headers
        self.parser = parser
        self.isLive = isLive
    }

    public var needsParser: Bool { parser != nil }
}

public struct SearchHit: Identifiable, Hashable, Codable, Sendable {
    public var siteKey: String
    public var siteName: String
    public var video: VideoSummary

    public var id: String { siteKey + "|" + video.vodId }
}

public struct LiveChannel: Identifiable, Hashable, Codable, Sendable {
    public var name: String
    public var url: String
    public var logo: String?
    public var group: String
    public var sourceName: String

    public var id: String { sourceName + "|" + group + "|" + name + "|" + url }
}

// MARK: - 错误

public enum TVBoxError: LocalizedError, Sendable {
    case badURL(String)
    case http(Int)
    case decoding(String)
    case unsupportedSite(String)
    case timeout
    case cancelled
    case script(String)

    public var errorDescription: String? {
        switch self {
        case .badURL(let value): return "地址无效：\(value)"
        case .http(let code): return "服务器返回 HTTP \(code)"
        case .decoding(let message): return "数据解析失败：\(message)"
        case .unsupportedSite(let message): return message
        case .timeout: return "请求超时"
        case .cancelled: return "请求已取消"
        case .script(let message): return "脚本执行失败：\(message)"
        }
    }
}

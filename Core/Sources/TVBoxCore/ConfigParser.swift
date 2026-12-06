import Foundation

/// TVBox 配置解析器。字段高度宽松，这里用 JSONSerialization 手工取值，
/// 避免 Codable 在 `"searchable": 1` / `"searchable": "1"` 之类的差异上失败。
public enum ConfigParser {

    public struct ParseResult {
        public var config: TVBoxConfig
        public var subConfigURLs: [String]
        public var raw: [String: Any]
    }

    public static func parse(data: Data) throws -> ParseResult {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw TVBoxError.decoding("配置根节点不是 JSON 对象")
        }

        var subURLs: [String] = []
        if let urls = root["urls"] as? [Any] {
            for item in urls {
                if let text = item as? String {
                    subURLs.append(text)
                } else if let dict = item as? [String: Any],
                          let url = anyString(dict["url"]) {
                    subURLs.append(url)
                }
            }
        }

        var config = TVBoxConfig.empty
        config.sites = (root["sites"] as? [Any])?.compactMap { parseSite($0) } ?? []
        config.lives = (root["lives"] as? [Any])?.compactMap { parseLive($0) } ?? []
        config.parses = (root["parses"] as? [Any])?.compactMap { parseParse($0) } ?? []
        config.flags = (root["flags"] as? [Any])?.compactMap { anyString($0) } ?? []
        config.spider = anyString(root["spider"])
        config.logo = anyString(root["logo"])
        config.wallpaper = anyString(root["wallpaper"])
        config.ads = (root["ads"] as? [Any])?.compactMap { anyString($0) } ?? []

        return ParseResult(config: config, subConfigURLs: subURLs, raw: root)
    }

    public static func merge(_ configs: [TVBoxConfig]) -> TVBoxConfig {
        var merged = TVBoxConfig.empty
        var seenSites = Set<String>()
        var seenLives = Set<String>()
        var seenParses = Set<String>()

        for config in configs {
            for site in config.sites where !seenSites.contains(site.key) {
                seenSites.insert(site.key)
                merged.sites.append(site)
            }
            for live in config.lives where !seenLives.contains(live.id) {
                seenLives.insert(live.id)
                merged.lives.append(live)
            }
            for parse in config.parses where !seenParses.contains(parse.id) {
                seenParses.insert(parse.id)
                merged.parses.append(parse)
            }
            for flag in config.flags where !merged.flags.contains(flag) {
                merged.flags.append(flag)
            }
            if merged.spider == nil { merged.spider = config.spider }
            if merged.logo == nil { merged.logo = config.logo }
            if merged.wallpaper == nil { merged.wallpaper = config.wallpaper }
        }
        return merged
    }

    // MARK: - 单项解析

    private static func parseSite(_ any: Any) -> Site? {
        guard let dict = any as? [String: Any] else { return nil }
        let name = anyString(dict["name"]) ?? "未命名"
        let api = anyString(dict["api"]) ?? ""
        var key = anyString(dict["key"]) ?? ""
        if key.isEmpty { key = name + "|" + api }

        return Site(
            key: key,
            name: name,
            type: intValue(dict["type"]) ?? 0,
            api: api,
            ext: dict["ext"].map(JSONValue.parse),
            searchable: boolValue(dict["searchable"]) ?? true,
            quickSearch: boolValue(dict["quickSearch"]) ?? false,
            filterable: boolValue(dict["filterable"]) ?? false,
            playerType: intValue(dict["playerType"]) ?? 0,
            jar: anyString(dict["jar"])
        )
    }

    private static func parseLive(_ any: Any) -> LiveSource? {
        guard let dict = any as? [String: Any] else { return nil }
        guard let url = anyString(dict["url"]), !url.isEmpty else { return nil }
        return LiveSource(
            name: anyString(dict["name"]) ?? "直播",
            type: intValue(dict["type"]) ?? 0,
            url: url,
            playerType: intValue(dict["playerType"]),
            ua: anyString(dict["ua"]),
            epg: anyString(dict["epg"]),
            ext: anyString(dict["ext"])
        )
    }

    private static func parseParse(_ any: Any) -> ParseSource? {
        guard let dict = any as? [String: Any] else { return nil }
        guard let url = anyString(dict["url"]), !url.isEmpty else { return nil }
        return ParseSource(
            name: anyString(dict["name"]) ?? "解析",
            type: intValue(dict["type"]) ?? 0,
            url: url,
            ext: dict["ext"].map(JSONValue.parse)
        )
    }

    // MARK: - 宽松取值

    static func anyString(_ any: Any?) -> String? {
        switch any {
        case let value as String: return value
        case let value as NSNumber:
            if CFGetTypeID(value) == CFBooleanGetTypeID() {
                return value.boolValue ? "1" : "0"
            }
            return value.stringValue
        default: return nil
        }
    }

    static func intValue(_ any: Any?) -> Int? {
        switch any {
        case let value as Int: return value
        case let value as Double: return Int(value)
        case let value as NSNumber: return value.intValue
        case let value as String: return Int(value) ?? Double(value).map(Int.init)
        case let value as Bool: return value ? 1 : 0
        default: return nil
        }
    }

    static func boolValue(_ any: Any?) -> Bool? {
        switch any {
        case let value as Bool: return value
        case let value as NSNumber: return value.boolValue
        case let value as String:
            return ["1", "true", "yes", "on"].contains(value.lowercased())
        default: return nil
        }
    }
}

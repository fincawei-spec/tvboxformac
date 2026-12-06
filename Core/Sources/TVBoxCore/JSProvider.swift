import Foundation

/// 把 drpy 规则的 JS 源接入统一 SiteProvider 接口。
public final class JSProvider: SiteProvider, @unchecked Sendable {
    public let site: Site
    private let config: TVBoxConfig
    private let http: SyncHTTPClient
    private let box = EngineBox()

    public init(site: Site, config: TVBoxConfig, http: SyncHTTPClient = URLSessionHTTPClient.shared) {
        self.site = site
        self.config = config
        self.http = http
    }

    private actor EngineBox {
        private var engine: JSEngine?

        func get(create: () async throws -> JSEngine) async throws -> JSEngine {
            if let engine { return engine }
            let engine = try await create()
            self.engine = engine
            return engine
        }
    }

    private var ruleText: String {
        if let ext = site.ext {
            if case .string(let text) = ext, !text.isEmpty {
                return text
            }
            if case .object = ext, let data = try? JSONEncoder().encode(ext),
               let text = String(data: data, encoding: .utf8) {
                return "var rule=" + text
            }
        }
        if site.api.lowercased().hasSuffix(".js") { return site.api }
        if site.api.lowercased().hasPrefix("http") { return site.api }
        return ""
    }

    private func ready() async throws -> JSEngine {
        let rule = ruleText
        guard !rule.isEmpty else {
            throw TVBoxError.unsupportedSite("源 \(site.name) 缺少可执行的 JS 规则")
        }
        let http = self.http
        return try await box.get {
            let engine = try JSEngine(http: http)
            try await engine.initialize(rule: rule)
            return engine
        }
    }

    // MARK: - SiteProvider

    public func categories() async throws -> [Category] {
        try await ready().home()
    }

    public func list(category: String, page: Int) async throws -> PagedVideos {
        try await ready().category(tid: category, page: page)
    }

    public func detail(id: String) async throws -> VideoDetail {
        var detail = try await ready().detail(id: id)
        detail.summary.siteKey = site.key
        detail.summary.siteName = site.name
        detail.parses = config.parses
        return detail
    }

    public func search(keyword: String) async throws -> [VideoSummary] {
        let items = try await ready().search(keyword: keyword)
        return items.map { item in
            var item = item
            item.siteKey = site.key
            item.siteName = site.name
            return item
        }
    }

    public func play(source: PlaySource, episode: Episode) async throws -> PlayInfo {
        let result = try await ready().play(flag: source.name, id: episode.url)
        return Self.makePlayInfo(
            url: result.url,
            headers: result.headers,
            needsParse: result.needsParse,
            parses: config.parses
        )
    }

    /// 把 JS 蜘蛛返回的地址按解析接口包装。抽成静态方法，方便单独验收。
    public static func makePlayInfo(
        url: String,
        headers: [String: String],
        needsParse: Bool,
        parses: [ParseSource]
    ) -> PlayInfo {
        if needsParse, let parser = parses.first(where: { $0.type == 0 }) {
            let encoded = URLHelper.encodeQueryValue(url)
            let target = parser.url.contains("?")
                ? parser.url + encoded
                : parser.url + "?url=" + encoded
            return PlayInfo(url: target, headers: headers, parser: parser.url)
        }
        return PlayInfo(url: url, headers: headers)
    }
}

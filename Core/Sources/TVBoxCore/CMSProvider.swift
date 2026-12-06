import Foundation

/// 苹果 CMS v10 一类的直连接口，同时兼容 JSON 与 XML 两种返回。
/// 这是 iOS 上最可靠的源类型：不需要任何 Android 运行时。
public final class CMSProvider: SiteProvider, @unchecked Sendable {
    public let site: Site
    public var parses: [ParseSource]
    private let http: HTTPClient

    public init(site: Site, http: HTTPClient = URLSessionHTTPClient.shared, parses: [ParseSource] = []) {
        self.site = site
        self.http = http
        self.parses = parses
    }

    // MARK: - 请求

    private func fetch(_ query: String) async throws -> String {
        let url = URLHelper.appendQuery(site.api, query)
        let response = try await http.send(HTTPRequest(url: url))
        guard (200...399).contains(response.statusCode) else {
            throw TVBoxError.http(response.statusCode)
        }
        return response.text
    }

    private func isXML(_ text: String) -> Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("<")
    }

    private func json(_ text: String) -> [String: Any]? {
        guard let data = text.data(using: .utf8) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    // MARK: - 分类

    public func categories() async throws -> [Category] {
        var lastError: Error?
        for query in ["ac=list", "ac=class", ""] {
            do {
                let text = try await fetch(query)
                if let categories = parseCategories(text), !categories.isEmpty {
                    return categories
                }
            } catch {
                lastError = error
            }
        }
        if let lastError { throw lastError }
        return []
    }

    private func parseCategories(_ text: String) -> [Category]? {
        if isXML(text) {
            guard let root = try? XMLDocument.parse(Data(text.utf8)) else { return nil }
            let nodes = root.allDescendants(named: "ty")
            let categories = nodes.compactMap { node -> Category? in
                let name = node.text
                guard !name.isEmpty else { return nil }
                let id = node.attributes["id"] ?? node.attributes["type_id"] ?? name
                return Category(id: id, name: name)
            }
            return categories.isEmpty ? nil : categories
        }

        guard let root = json(text) else { return nil }
        let raw = (root["class"] as? [Any]) ?? (root["categories"] as? [Any])
        guard let raw else { return nil }
        return raw.compactMap { item in
            guard let dict = item as? [String: Any] else { return nil }
            let name = ConfigParser.anyString(dict["type_name"]) ?? ConfigParser.anyString(dict["name"]) ?? ""
            let id = ConfigParser.anyString(dict["type_id"]) ?? ConfigParser.anyString(dict["id"]) ?? name
            guard !name.isEmpty else { return nil }
            return Category(id: id, name: name)
        }
    }

    // MARK: - 列表

    public func list(category: String, page: Int) async throws -> PagedVideos {
        let encoded = URLHelper.encodeQueryValue(category)
        let candidates = [
            "ac=videolist&t=\(encoded)&pg=\(page)",
            "ac=detail&t=\(encoded)&pg=\(page)",
            "ac=videolist&t=\(encoded)&page=\(page)"
        ]
        var lastError: Error?
        for query in candidates {
            do {
                let text = try await fetch(query)
                let result = parseList(text, page: page)
                if !result.items.isEmpty || result.pageCount > 0 {
                    return result
                }
            } catch {
                lastError = error
            }
        }
        if let lastError { throw lastError }
        return PagedVideos(items: [], page: page, pageCount: page)
    }

    private func parseList(_ text: String, page: Int) -> PagedVideos {
        if isXML(text), let root = try? XMLDocument.parse(Data(text.utf8)) {
            let videos = root.allDescendants(named: "video")
            let listNode = root.allDescendants(named: "list").first
            let pageCount = Int(listNode?.attributes["pagecount"] ?? "") ?? page
            let total = Int(listNode?.attributes["recordcount"] ?? "")
            return PagedVideos(
                items: videos.compactMap { summary(fromXML: $0) },
                page: Int(listNode?.attributes["page"] ?? "") ?? page,
                pageCount: max(pageCount, page),
                total: total
            )
        }

        guard let root = json(text) else {
            return PagedVideos(items: [], page: page, pageCount: page)
        }
        let raw = (root["list"] as? [Any]) ?? []
        let items = raw.compactMap { item -> VideoSummary? in
            guard let dict = item as? [String: Any] else { return nil }
            return summary(fromJSON: dict)
        }
        let pageCount = ConfigParser.intValue(root["pagecount"]) ?? page
        return PagedVideos(
            items: items,
            page: ConfigParser.intValue(root["page"]) ?? page,
            pageCount: max(pageCount, page),
            total: ConfigParser.intValue(root["total"])
        )
    }

    // MARK: - 详情

    public func detail(id: String) async throws -> VideoDetail {
        let encoded = URLHelper.encodeQueryValue(id)
        let candidates = [
            "ac=videolist&ids=\(encoded)",
            "ac=detail&ids=\(encoded)",
            "ac=videolist&id=\(encoded)"
        ]
        var lastError: Error?
        for query in candidates {
            do {
                let text = try await fetch(query)
                if let detail = parseDetail(text, id: id) {
                    return detail
                }
            } catch {
                lastError = error
            }
        }
        if let lastError { throw lastError }
        throw TVBoxError.decoding("详情为空：\(site.name) / \(id)")
    }

    private func parseDetail(_ text: String, id: String) -> VideoDetail? {
        if isXML(text), let root = try? XMLDocument.parse(Data(text.utf8)) {
            guard let video = root.allDescendants(named: "video").first else { return nil }
            var detail = VideoDetail(summary: summary(fromXML: video) ?? VideoSummary(vodId: id, name: ""))
            detail.content = video.value("des") ?? video.value("content") ?? ""
            detail.actor = video.value("actor") ?? ""
            detail.director = video.value("director") ?? ""

            if let dl = video.child("dl") {
                for (index, dd) in dl.children(named: "dd").enumerated() {
                    let flag = dd.attributes["flag"] ?? "线路\(index + 1)"
                    let episodes = PlayURLParser.episodes(from: dd.text)
                    if !episodes.isEmpty {
                        detail.playSources.append(PlaySource(name: flag, episodes: episodes))
                    }
                }
            }
            return detail
        }

        guard let root = json(text),
              let list = root["list"] as? [Any],
              let first = list.first as? [String: Any] else {
            return nil
        }

        var summary = summary(fromJSON: first) ?? VideoSummary(vodId: id, name: "")
        if summary.vodId.isEmpty { summary.vodId = id }
        var detail = VideoDetail(summary: summary)
        detail.content = stripHTML(ConfigParser.anyString(first["vod_content"]) ?? "")
        detail.actor = ConfigParser.anyString(first["vod_actor"]) ?? ""
        detail.director = ConfigParser.anyString(first["vod_director"]) ?? ""
        detail.playSources = PlayURLParser.sources(
            from: ConfigParser.anyString(first["vod_play_from"]),
            url: ConfigParser.anyString(first["vod_play_url"])
        )
        return detail
    }

    // MARK: - 单项转换

    private func summary(fromJSON dict: [String: Any]) -> VideoSummary? {
        let name = ConfigParser.anyString(dict["vod_name"]) ?? ""
        let id = ConfigParser.anyString(dict["vod_id"]) ?? ""
        guard !name.isEmpty else { return nil }
        return VideoSummary(
            vodId: id,
            name: name,
            pic: normalizePic(ConfigParser.anyString(dict["vod_pic"])),
            remarks: ConfigParser.anyString(dict["vod_remarks"]) ?? ConfigParser.anyString(dict["vod_note"]),
            year: ConfigParser.anyString(dict["vod_year"]),
            area: ConfigParser.anyString(dict["vod_area"]),
            typeName: ConfigParser.anyString(dict["vod_type_name"]) ?? ConfigParser.anyString(dict["type_name"]),
            siteKey: site.key,
            siteName: site.name
        )
    }

    private func summary(fromXML node: XMLNode) -> VideoSummary? {
        let name = node.value("name") ?? ""
        let id = node.value("id") ?? ""
        guard !name.isEmpty else { return nil }
        return VideoSummary(
            vodId: id,
            name: name,
            pic: normalizePic(node.value("pic")),
            remarks: node.value("note") ?? node.value("state"),
            year: node.value("year"),
            area: node.value("area"),
            typeName: node.value("type"),
            siteKey: site.key,
            siteName: site.name
        )
    }

    private func normalizePic(_ value: String?) -> String? {
        guard let value, !value.isEmpty else { return nil }
        if value.hasPrefix("//") { return "https:" + value }
        return value
    }

    private func stripHTML(_ text: String) -> String {
        var result = text
        result = result.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
        result = result.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        result = result.replacingOccurrences(of: "&nbsp;", with: " ")
        result = result.replacingOccurrences(of: "&amp;", with: "&")
        result = result.replacingOccurrences(of: "&lt;", with: "<")
        result = result.replacingOccurrences(of: "&gt;", with: ">")
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 搜索

    public func search(keyword: String) async throws -> [VideoSummary] {
        let encoded = URLHelper.encodeQueryValue(keyword)
        let candidates = [
            "wd=\(encoded)",
            "ac=videolist&wd=\(encoded)",
            "ac=detail&wd=\(encoded)"
        ]
        var lastError: Error?
        for query in candidates {
            do {
                let text = try await fetch(query)
                let result = parseList(text, page: 1)
                if !result.items.isEmpty { return result.items }
            } catch {
                lastError = error
            }
        }
        if let lastError { throw lastError }
        return []
    }

    // MARK: - 播放

    public func play(source: PlaySource, episode: Episode) async throws -> PlayInfo {
        let url = episode.url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { throw TVBoxError.badURL(episode.url) }

        if isDirectMedia(url) {
            return PlayInfo(url: url, headers: [:])
        }

        if let parser = parses.first(where: { $0.type == 0 }) {
            let target = parser.url + (parser.url.contains("?") ? "" : "?url=") + URLHelper.encodeQueryValue(url)
            return PlayInfo(url: target, parser: parser.url)
        }

        // 没有解析接口时仍交给播放器尝试，至少不会是死路。
        return PlayInfo(url: url)
    }

    private func isDirectMedia(_ url: String) -> Bool {
        let lower = url.lowercased()
        let extensions = [".m3u8", ".mp4", ".flv", ".mkv", ".mov", ".ts", ".avi", ".wmv", ".m4v", ".webm"]
        if extensions.contains(where: { lower.contains($0) }) { return true }
        if lower.hasPrefix("rtmp://") || lower.hasPrefix("rtsp://") { return true }
        if lower.hasPrefix("magnet:") { return false }
        return false
    }
}

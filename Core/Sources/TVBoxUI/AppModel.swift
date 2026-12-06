import Foundation
import Observation
import TVBoxCore

/// 全局状态：配置、站点、搜索聚合、直播源、收藏与历史。
/// 视图层只和它打交道，所有网络访问都收敛在这里。
@MainActor
@Observable
public final class AppModel {
    public static let shared = AppModel()

    public enum ConfigPhase: Equatable {
        case idle
        case loading
        case ready(Date?)
        case failed(String)

        public var isLoading: Bool {
            if case .loading = self { return true }
            return false
        }

        public var errorMessage: String? {
            if case .failed(let message) = self { return message }
            return nil
        }
    }

    // MARK: 对外状态

    public private(set) var phase: ConfigPhase = .idle
    public private(set) var config: TVBoxConfig = .empty
    /// 只包含本 App 能驱动的站点（CMS 直连 + JS 蜘蛛）。
    public private(set) var sites: [Site] = []
    /// 配置里因为依赖 jar / csp 而无法运行的站点数量，用于设置页说明。
    public private(set) var unsupportedSiteCount = 0
    public private(set) var configUpdatedAt: Date?

    public private(set) var history: [WatchRecord] = []
    public private(set) var favorites: [FavoriteRecord] = []

    public private(set) var liveChannels: [LiveChannel] = []
    public private(set) var liveLoading = false
    public private(set) var liveError: String?

    public var selectedSiteKey: String? {
        didSet {
            guard oldValue != selectedSiteKey else { return }
            library.updateSettings { [key = selectedSiteKey] in $0.selectedSiteKey = key }
        }
    }

    // MARK: 内部

    private let library = Library.shared
    private let http = URLSessionHTTPClient.shared
    private var providers: [String: SiteProvider] = [:]
    private var liveLoaded = false

    private init() {
        history = library.history
        favorites = library.favorites
        selectedSiteKey = library.settings.selectedSiteKey
        if let stored = library.storedConfig {
            do {
                try apply(text: stored.json, url: stored.sourceURL, persist: false)
                configUpdatedAt = stored.updatedAt
                phase = .ready(stored.updatedAt)
            } catch {
                phase = .failed("本地配置损坏：\(error.localizedDescription)")
            }
        }
    }

    // MARK: 配置

    public var configURL: String {
        library.settings.configURL
    }

    public var activeSite: Site? {
        if let key = selectedSiteKey, let match = sites.first(where: { $0.key == key }) {
            return match
        }
        return sites.first
    }

    public func selectSite(_ site: Site) {
        selectedSiteKey = site.key
    }

    /// 从网络加载配置（支持 urls 多仓，最多合并 8 个子配置）。
    public func loadConfig(urlString: String) async {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed), url.scheme != nil else {
            phase = .failed("请填写合法的配置地址")
            return
        }

        phase = .loading
        do {
            let text = try await fetchText(trimmed)
            let result = try ConfigParser.parse(data: Data(text.utf8))
            var merged = result.config

            if !result.subConfigURLs.isEmpty {
                let subTexts = await fetchSubConfigs(result.subConfigURLs)
                for sub in subTexts {
                    if let subResult = try? ConfigParser.parse(data: Data(sub.utf8)) {
                        merged = ConfigParser.merge([merged, subResult.config])
                    }
                }
            }

            try apply(config: merged, raw: text, url: trimmed, persist: true)
            library.updateSettings { $0.configURL = trimmed }
        } catch {
            phase = .failed(Self.describe(error))
        }
    }

    /// 直接粘贴 JSON 配置文本导入。
    public func loadConfig(text: String, sourceURL: String = "本地导入") async {
        phase = .loading
        do {
            try apply(text: text, url: sourceURL, persist: true)
            library.updateSettings { $0.configURL = sourceURL }
        } catch {
            phase = .failed(Self.describe(error))
        }
    }

    public func clearConfig() {
        library.clearConfig()
        library.updateSettings { $0.configURL = "" }
        config = .empty
        sites = []
        unsupportedSiteCount = 0
        providers.removeAll()
        selectedSiteKey = nil
        configUpdatedAt = nil
        liveChannels = []
        liveLoaded = false
        phase = .idle
    }

    private func apply(text: String, url: String, persist: Bool) throws {
        let result = try ConfigParser.parse(data: Data(text.utf8))
        try apply(config: result.config, raw: text, url: url, persist: persist)
    }

    private func apply(config incoming: TVBoxConfig, raw: String, url: String, persist: Bool) throws {
        config = incoming
        providers.removeAll()

        let native = incoming.sites.filter(\.isNativeSupported)
        sites = native
        unsupportedSiteCount = incoming.sites.count - native.count

        if selectedSiteKey == nil || !native.contains(where: { $0.key == selectedSiteKey }) {
            selectedSiteKey = native.first?.key
        }

        let now = Date()
        configUpdatedAt = now
        phase = .ready(now)
        if persist { library.saveConfig(url: url, json: raw) }
    }

    private func fetchText(_ url: String) async throws -> String {
        let response = try await http.send(HTTPRequest(url: url))
        guard (200...399).contains(response.statusCode) else {
            throw TVBoxError.http(response.statusCode)
        }
        return response.text
    }

    private func fetchSubConfigs(_ urls: [String]) async -> [String] {
        await withTaskGroup(of: String?.self) { group in
            for url in urls.prefix(8) {
                group.addTask { [weak self] in
                    guard let self else { return nil }
                    return try? await self.fetchText(url)
                }
            }
            var texts: [String] = []
            for await text in group {
                if let text, !text.isEmpty { texts.append(text) }
            }
            return texts
        }
    }

    nonisolated private static func describe(_ error: Error) -> String {
        if let tvbox = error as? TVBoxError {
            return tvbox.errorDescription ?? "\(tvbox)"
        }
        return error.localizedDescription
    }

    // MARK: 源访问

    public func provider(for site: Site) -> SiteProvider? {
        if let cached = providers[site.key] { return cached }
        let provider = ProviderFactory.make(site: site, config: config)
        if let provider { providers[site.key] = provider }
        return provider
    }

    public func categories(for site: Site) async throws -> [TVBoxCore.Category] {
        guard let provider = provider(for: site) else {
            throw TVBoxError.unsupportedSite(site.unsupportedReason ?? "该源无法在 iOS 上运行")
        }
        return try await provider.categories()
    }

    public func list(for site: Site, category: String, page: Int) async throws -> PagedVideos {
        guard let provider = provider(for: site) else {
            throw TVBoxError.unsupportedSite(site.unsupportedReason ?? "该源无法在 iOS 上运行")
        }
        var result = try await provider.list(category: category, page: page)
        result.items = tag(result.items, with: site)
        return result
    }

    public func detail(for summary: VideoSummary) async throws -> VideoDetail {
        let site = resolveSite(for: summary)
        guard let site, let provider = provider(for: site) else {
            throw TVBoxError.unsupportedSite("找不到该视频所属的站点")
        }
        var detail = try await provider.detail(id: summary.vodId)
        detail.summary.siteKey = site.key
        detail.summary.siteName = site.name
        if detail.summary.pic == nil { detail.summary.pic = summary.pic }
        detail.parses = config.parses
        return detail
    }

    public func play(
        site: Site,
        source: PlaySource,
        episode: Episode
    ) async throws -> PlayInfo {
        guard let provider = provider(for: site) else {
            throw TVBoxError.unsupportedSite(site.unsupportedReason ?? "该源无法在 iOS 上运行")
        }
        return try await provider.play(source: source, episode: episode)
    }

    private func tag(_ items: [VideoSummary], with site: Site) -> [VideoSummary] {
        items.map { item in
            var item = item
            item.siteKey = site.key
            item.siteName = site.name
            return item
        }
    }

    private func resolveSite(for summary: VideoSummary) -> Site? {
        if let key = summary.siteKey, let site = sites.first(where: { $0.key == key }) {
            return site
        }
        return activeSite
    }

    // MARK: 聚合搜索

    public struct SiteSearchResult: Identifiable, Sendable {
        public var site: Site
        public var items: [VideoSummary]
        public var error: String?
        public var id: String { site.key }
    }

    /// 并行搜索所有可用站点，单个站点 12 秒超时，慢站点不阻塞结果。
    public func search(
        keyword: String,
        limitPerSite: Int = 20,
        progress: (@MainActor (SiteSearchResult) -> Void)? = nil
    ) async -> [SiteSearchResult] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let targets = sites

        return await withTaskGroup(of: SiteSearchResult.self) { group in
            for site in targets {
                group.addTask { [weak self] in
                    guard let self else {
                        return SiteSearchResult(site: site, items: [], error: "已释放")
                    }
                    do {
                        let items = try await Self.withTimeout(seconds: 12) {
                            guard let provider = await self.provider(for: site) else {
                                throw TVBoxError.unsupportedSite("该源不支持搜索")
                            }
                            return try await provider.search(keyword: trimmed)
                        }
                        let tagged = await self.tag(items, with: site)
                        return SiteSearchResult(
                            site: site,
                            items: Array(tagged.prefix(limitPerSite)),
                            error: nil
                        )
                    } catch {
                        return SiteSearchResult(site: site, items: [], error: Self.describe(error))
                    }
                }
            }

            var results: [SiteSearchResult] = []
            for await result in group {
                if !result.items.isEmpty || result.error == nil {
                    results.append(result)
                    if let progress {
                        progress(result)
                    }
                }
            }
            let order = Dictionary(uniqueKeysWithValues: targets.enumerated().map { ($0.element.key, $0.offset) })
            return results.sorted { (order[$0.site.key] ?? 0) < (order[$1.site.key] ?? 0) }
        }
    }

    private nonisolated static func withTimeout<T: Sendable>(
        seconds: Double,
        _ work: @escaping @Sendable () async throws -> T
    ) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await work() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                throw TVBoxError.timeout
            }
            defer { group.cancelAll() }
            guard let value = try await group.next() else { throw TVBoxError.timeout }
            return value
        }
    }

    // MARK: 直播

    public var liveGroups: [(group: String, channels: [LiveChannel])] {
        let grouped = Dictionary(grouping: liveChannels, by: \.group)
        return grouped
            .map { (group: $0.key, channels: $0.value) }
            .sorted { lhs, rhs in
                if lhs.group == "默认" { return false }
                if rhs.group == "默认" { return true }
                return lhs.group.localizedStandardCompare(rhs.group) == .orderedAscending
            }
    }

    public func loadLiveIfNeeded() async {
        if liveLoaded || liveLoading { return }
        await reloadLive()
    }

    public func reloadLive() async {
        guard !config.lives.isEmpty else {
            liveChannels = []
            liveError = "当前配置没有直播源"
            return
        }
        liveLoading = true
        liveError = nil
        defer { liveLoading = false }

        var collected: [LiveChannel] = []
        for source in config.lives.prefix(10) {
            let trimmed = source.url.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if let text = try? await fetchText(trimmed) {
                collected.append(contentsOf: LiveParser.parse(text: text, sourceName: source.name))
            }
        }

        liveChannels = collected
        liveLoaded = !collected.isEmpty
        if collected.isEmpty {
            liveError = "直播源没有解析出频道，可能地址失效或需要特定网络环境"
        }
    }

    public func liveURL(for channel: LiveChannel) -> PlayInfo {
        PlayInfo(url: channel.url, isLive: true)
    }

    // MARK: 收藏 / 历史

    public func isFavorite(_ summary: VideoSummary) -> Bool {
        guard let key = summary.siteKey else { return false }
        return favorites.contains { $0.siteKey == key && $0.video.vodId == summary.vodId }
    }

    public func toggleFavorite(_ summary: VideoSummary) {
        guard let key = summary.siteKey else { return }
        library.toggleFavorite(siteKey: key, siteName: summary.siteName ?? "", video: summary)
        favorites = library.favorites
    }

    public func recordWatch(
        site: Site,
        summary: VideoSummary,
        source: PlaySource,
        sourceIndex: Int,
        episode: Episode,
        position: Double,
        duration: Double
    ) {
        var summary = summary
        summary.siteKey = site.key
        summary.siteName = site.name
        let record = WatchRecord(
            siteKey: site.key,
            siteName: site.name,
            video: summary,
            sourceName: source.name,
            sourceIndex: sourceIndex,
            episodeIndex: episode.index,
            episodeName: episode.name,
            position: position,
            duration: duration
        )
        library.recordWatch(record)
        history = library.history
    }

    public func watchRecord(for summary: VideoSummary) -> WatchRecord? {
        guard let key = summary.siteKey else { return nil }
        return history.first { $0.siteKey == key && $0.video.vodId == summary.vodId }
    }

    public func removeHistory(_ record: WatchRecord) {
        library.removeHistory(id: record.id)
        history = library.history
    }

    public func clearHistory() {
        library.clearHistory()
        history = []
    }

    public func removeFavorite(_ record: FavoriteRecord) {
        library.toggleFavorite(siteKey: record.siteKey, siteName: record.siteName, video: record.video)
        favorites = library.favorites
    }
}

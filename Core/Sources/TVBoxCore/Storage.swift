import Foundation

public struct StoredConfig: Codable, Sendable {
    public var sourceURL: String
    public var updatedAt: Date
    public var json: String

    public init(sourceURL: String, updatedAt: Date = Date(), json: String) {
        self.sourceURL = sourceURL
        self.updatedAt = updatedAt
        self.json = json
    }
}

public struct WatchRecord: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var siteKey: String
    public var siteName: String
    public var video: VideoSummary
    public var sourceName: String
    public var sourceIndex: Int
    public var episodeIndex: Int
    public var episodeName: String
    public var position: Double
    public var duration: Double
    public var updatedAt: Date
    public var playSources: [PlaySource]?

    public init(
        siteKey: String,
        siteName: String,
        video: VideoSummary,
        sourceName: String,
        sourceIndex: Int,
        episodeIndex: Int,
        episodeName: String,
        position: Double,
        duration: Double,
        updatedAt: Date = Date(),
        playSources: [PlaySource]? = nil
    ) {
        self.id = siteKey + "|" + video.vodId
        self.siteKey = siteKey
        self.siteName = siteName
        self.video = video
        self.sourceName = sourceName
        self.sourceIndex = sourceIndex
        self.episodeIndex = episodeIndex
        self.episodeName = episodeName
        self.position = position
        self.duration = duration
        self.updatedAt = updatedAt
        self.playSources = playSources
    }

    public var progress: Double {
        guard duration > 0 else { return 0 }
        return min(max(position / duration, 0), 1)
    }
}

public struct FavoriteRecord: Codable, Identifiable, Hashable, Sendable {
    public var id: String
    public var siteKey: String
    public var siteName: String
    public var video: VideoSummary
    public var addedAt: Date

    public init(siteKey: String, siteName: String, video: VideoSummary, addedAt: Date = Date()) {
        self.id = siteKey + "|" + video.vodId
        self.siteKey = siteKey
        self.siteName = siteName
        self.video = video
        self.addedAt = addedAt
    }
}

public struct AppSettings: Codable, Sendable {
    public var configURL: String
    public var selectedSiteKey: String?
    public var autoPlayNext: Bool
    public var preferLandscapeFullscreen: Bool

    public init(
        configURL: String = "",
        selectedSiteKey: String? = nil,
        autoPlayNext: Bool = true,
        preferLandscapeFullscreen: Bool = true
    ) {
        self.configURL = configURL
        self.selectedSiteKey = selectedSiteKey
        self.autoPlayNext = autoPlayNext
        self.preferLandscapeFullscreen = preferLandscapeFullscreen
    }

    public static let `default` = AppSettings()
}

public final class DiskStore: @unchecked Sendable {
    public let root: URL
    private let lock = NSLock()
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(root: URL? = nil) {
        if let root {
            self.root = root
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.root = base.appendingPathComponent("TVBox", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: self.root, withIntermediateDirectories: true)

        encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
    }

    public func read<T: Decodable>(_ type: T.Type, name: String) -> T? {
        lock.lock()
        defer { lock.unlock() }
        let url = root.appendingPathComponent(name + ".json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decoder.decode(type, from: data)
    }

    public func write<T: Encodable>(_ value: T, name: String) {
        lock.lock()
        defer { lock.unlock() }
        let url = root.appendingPathComponent(name + ".json")
        guard let data = try? encoder.encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }

    public func remove(name: String) {
        lock.lock()
        defer { lock.unlock() }
        let url = root.appendingPathComponent(name + ".json")
        try? FileManager.default.removeItem(at: url)
    }

    public func clearAll() {
        lock.lock()
        defer { lock.unlock() }
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
}

/// 配置缓存、历史、收藏、设置的统一入口。
public final class Library: @unchecked Sendable {
    public static let shared = Library()

    private let store: DiskStore
    private let lock = NSLock()
    private var cachedSettings: AppSettings
    private var cachedHistory: [WatchRecord]
    private var cachedFavorites: [FavoriteRecord]

    public init(store: DiskStore = DiskStore()) {
        self.store = store
        cachedSettings = store.read(AppSettings.self, name: "settings") ?? .default
        cachedHistory = store.read([WatchRecord].self, name: "history") ?? []
        cachedFavorites = store.read([FavoriteRecord].self, name: "favorites") ?? []
    }

    // MARK: 设置

    public var settings: AppSettings {
        lock.lock(); defer { lock.unlock() }
        return cachedSettings
    }

    public func updateSettings(_ mutate: (inout AppSettings) -> Void) {
        lock.lock(); defer { lock.unlock() }
        mutate(&cachedSettings)
        store.write(cachedSettings, name: "settings")
    }

    // MARK: 配置缓存

    public var storedConfig: StoredConfig? {
        store.read(StoredConfig.self, name: "config")
    }

    public func saveConfig(url: String, json: String) {
        store.write(StoredConfig(sourceURL: url, json: json), name: "config")
    }

    public func clearConfig() {
        store.remove(name: "config")
    }

    // MARK: 历史

    public private(set) var history: [WatchRecord] {
        get {
            lock.lock(); defer { lock.unlock() }
            return cachedHistory
        }
        set {
            lock.lock(); defer { lock.unlock() }
            cachedHistory = newValue
            store.write(newValue, name: "history")
        }
    }

    public func recordWatch(_ record: WatchRecord) {
        lock.lock(); defer { lock.unlock() }
        cachedHistory.removeAll { $0.id == record.id }
        cachedHistory.insert(record, at: 0)
        if cachedHistory.count > 200 { cachedHistory.removeLast(cachedHistory.count - 200) }
        store.write(cachedHistory, name: "history")
    }

    public func watchRecord(siteKey: String, vodId: String) -> WatchRecord? {
        lock.lock(); defer { lock.unlock() }
        return cachedHistory.first { $0.siteKey == siteKey && $0.video.vodId == vodId }
    }

    public func removeHistory(id: String) {
        lock.lock(); defer { lock.unlock() }
        cachedHistory.removeAll { $0.id == id }
        store.write(cachedHistory, name: "history")
    }

    public func clearHistory() {
        lock.lock(); defer { lock.unlock() }
        cachedHistory = []
        store.write(cachedHistory, name: "history")
    }

    // MARK: 收藏

    public private(set) var favorites: [FavoriteRecord] {
        get {
            lock.lock(); defer { lock.unlock() }
            return cachedFavorites
        }
        set {
            lock.lock(); defer { lock.unlock() }
            cachedFavorites = newValue
            store.write(newValue, name: "favorites")
        }
    }

    public func isFavorite(siteKey: String, vodId: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return cachedFavorites.contains { $0.siteKey == siteKey && $0.video.vodId == vodId }
    }

    public func toggleFavorite(siteKey: String, siteName: String, video: VideoSummary) {
        lock.lock(); defer { lock.unlock() }
        let id = siteKey + "|" + video.vodId
        if let index = cachedFavorites.firstIndex(where: { $0.id == id }) {
            cachedFavorites.remove(at: index)
        } else {
            cachedFavorites.insert(
                FavoriteRecord(siteKey: siteKey, siteName: siteName, video: video),
                at: 0
            )
        }
        store.write(cachedFavorites, name: "favorites")
    }

    public func clearAll() {
        lock.lock(); defer { lock.unlock() }
        cachedHistory = []
        cachedFavorites = []
        cachedSettings = .default
        store.clearAll()
    }
}

import Foundation

/// 所有内容源统一的访问接口。iOS 上只有两类实现：
/// - `CMSProvider`：苹果 CMS v10 风格的 JSON / XML 直连接口
/// - `JSProvider`：TVBox JS 蜘蛛（drpy 规则）
public protocol SiteProvider: AnyObject, Sendable {
    var site: Site { get }
    func categories() async throws -> [Category]
    func list(category: String, page: Int) async throws -> PagedVideos
    func detail(id: String) async throws -> VideoDetail
    func search(keyword: String) async throws -> [VideoSummary]
    func play(source: PlaySource, episode: Episode) async throws -> PlayInfo
}

public extension SiteProvider {
    func play(source: PlaySource, episode: Episode) async throws -> PlayInfo {
        PlayInfo(url: episode.url)
    }
}

public enum ProviderFactory {
    public static func make(
        site: Site,
        config: TVBoxConfig,
        http: HTTPClient = URLSessionHTTPClient.shared
    ) -> SiteProvider? {
        switch site.kind {
        case .cms:
            let provider = CMSProvider(site: site, http: http)
            provider.parses = config.parses
            return provider
        case .spiderJar:
            if site.ext?.stringValue != nil, site.isNativeSupported {
                let syncHTTP = (http as? SyncHTTPClient) ?? URLSessionHTTPClient.shared
                return JSProvider(site: site, config: config, http: syncHTTP)
            }
            return nil
        default:
            return nil
        }
    }
}

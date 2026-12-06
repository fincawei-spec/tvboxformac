import SwiftUI
import Foundation
import TVBoxCore

/// 带内存缓存的远程图片。SwiftUI 自带的 AsyncImage 不复用已解码的图片，
/// 列表滚动时会反复下载，这里用 NSCache 兜一层。
public final class ImageCache: @unchecked Sendable {
    public static let shared = ImageCache()

    private let cache = NSCache<NSString, PlatformImage>()
    private let session: URLSession

    public init() {
        cache.countLimit = 240
        let configuration = URLSessionConfiguration.default
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.timeoutIntervalForRequest = 20
        configuration.httpAdditionalHeaders = ["User-Agent": URLSessionHTTPClient.defaultUserAgent]
        session = URLSession(configuration: configuration)
        cache.totalCostLimit = 96 * 1024 * 1024
    }

    public func cached(_ url: String) -> PlatformImage? {
        cache.object(forKey: url as NSString)
    }

    public func load(_ url: String) async -> PlatformImage? {
        if let hit = cached(url) { return hit }
        guard let realURL = URL(string: url), realURL.scheme != nil else { return nil }
        do {
            let (data, _) = try await session.data(from: realURL)
            guard let image = PlatformImage(data: data) else { return nil }
            cache.setObject(image, forKey: url as NSString, cost: data.count)
            return image
        } catch {
            return nil
        }
    }
}

public struct RemoteImage: View {
    public let url: String?
    public var contentMode: ContentMode = .fill

    @State private var image: PlatformImage?
    @State private var failed = false

    public init(url: String?, contentMode: ContentMode = .fill) {
        self.url = url
        self.contentMode = contentMode
    }

    public var body: some View {
        ZStack {
            if let image {
                Image(platformImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
                    .transition(.opacity)
            } else {
                TVTheme.placeholderGradient
                if failed {
                    Image(systemName: "photo")
                        .font(.title3)
                        .foregroundStyle(.white.opacity(0.45))
                } else {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white.opacity(0.6))
                }
            }
        }
        .clipped()
        .task(id: url) { await load() }
    }

    private func load() async {
        guard let url, !url.isEmpty else {
            failed = true
            return
        }
        if let cached = ImageCache.shared.cached(url) {
            image = cached
            return
        }
        let loaded = await ImageCache.shared.load(url)
        if Task.isCancelled { return }
        image = loaded
        failed = loaded == nil
    }
}

/// 海报尺寸容器：保持 2:3，小屏小一点，iPad 上大一点。
public struct PosterFrame<Content: View>: View {
    public var width: CGFloat?
    @ViewBuilder public var content: () -> Content

    public init(width: CGFloat? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.width = width
        self.content = content
    }

    public var body: some View {
        content()
            .aspectRatio(TVTheme.posterRatio, contentMode: .fit)
            .frame(width: width)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.06), lineWidth: 1)
            )
    }
}

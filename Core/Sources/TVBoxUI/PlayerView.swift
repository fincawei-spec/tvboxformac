import SwiftUI
import AVKit
import AVFoundation
import WebKit
import TVBoxCore

#if os(iOS)
import UIKit
#endif

/// 一次点播会话的上下文：从详情页带入，播放器内部切换剧集时复用。
public struct PlaySession {
    public var site: Site
    public var detail: VideoDetail
    public var sourceIndex: Int
    public var episodeIndex: Int
    public var initialInfo: PlayInfo

    public init(
        site: Site,
        detail: VideoDetail,
        sourceIndex: Int,
        episodeIndex: Int,
        initialInfo: PlayInfo
    ) {
        self.site = site
        self.detail = detail
        self.sourceIndex = sourceIndex
        self.episodeIndex = episodeIndex
        self.initialInfo = initialInfo
    }
}

public enum PlayerMode {
    case episode(PlaySession)
    case live(LiveChannel)
}

public struct PlayerView: View {
    public let mode: PlayerMode

    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var player = AVPlayer()
    @State private var info: PlayInfo?
    @State private var titleText: String = ""
    @State private var episodeText: String = ""
    @State private var loading = true
    @State private var error: String?
    @State private var sourceIndex = 0
    @State private var episodeIndex = 0
    @State private var showEpisodes = false
    @State private var timeObserver: Any?
    @State private var endObserver: NSObjectProtocol?
    @State private var started = false

    public init(mode: PlayerMode) {
        self.mode = mode
        switch mode {
        case .episode(let session):
            _sourceIndex = State(initialValue: session.sourceIndex)
            _episodeIndex = State(initialValue: session.episodeIndex)
            _info = State(initialValue: session.initialInfo)
            _titleText = State(initialValue: session.detail.summary.name)
            _episodeText = State(initialValue: Self.episodeName(in: session, index: session.episodeIndex))
            _loading = State(initialValue: false)
        case .live(let channel):
            _info = State(initialValue: PlayInfo(url: channel.url, isLive: true))
            _titleText = State(initialValue: channel.name)
            _loading = State(initialValue: false)
        }
    }

    public var body: some View {
        ZStack {
            TVTheme.playerBackground.ignoresSafeArea()

            if let info {
                if Self.requiresWeb(info) {
                    WebPlayerView(url: info.url)
                        .ignoresSafeArea()
                } else if isBlockedScheme(info.url) {
                    unsupported(info.url)
                } else {
                    VideoSurface(player: player, isLive: info.isLive)
                        .ignoresSafeArea()
                }
            }

            if loading {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
            }

            if let error {
                errorOverlay(error)
            }

            VStack(spacing: 0) {
                topBar
                Spacer()
                bottomBar
            }
        }
        .onAppear(perform: start)
        .onDisappear(perform: stop)
        .sheet(isPresented: $showEpisodes) {
            episodePicker
        }
    }

    // MARK: 顶栏 / 底栏

    private var topBar: some View {
        HStack(alignment: .center, spacing: 12) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(.black.opacity(0.35), in: Circle())
            }
            .buttonStyle(.plain)

            VStack(alignment: .leading, spacing: 2) {
                Text(titleText)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if !episodeText.isEmpty {
                    Text(episodeText)
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
            }

            Spacer()

            if session != nil {
                Button {
                    showEpisodes = true
                } label: {
                    Label("选集", systemImage: "list.bullet")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(.black.opacity(0.35), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            LinearGradient(
                colors: [.black.opacity(0.65), .clear],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    @ViewBuilder
    private var bottomBar: some View {
        if session != nil {
            HStack {
                Spacer()
                if let next = nextEpisode {
                    Button {
                        Task { await playEpisode(next.index) }
                    } label: {
                        Label("下一集 · \(Self.displayName(next, index: next.index))", systemImage: "forward.end.fill")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(.black.opacity(0.4), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 20)
        }
    }

    private func errorOverlay(_ message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.largeTitle)
                .foregroundStyle(TVTheme.gold)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.85))
                .multilineTextAlignment(.center)
            Button("关闭") { dismiss() }
                .buttonStyle(.borderedProminent)
                .tint(TVTheme.accent)
        }
        .padding(24)
        .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .padding(32)
    }

    private func unsupported(_ url: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "play.slash")
                .font(.largeTitle)
                .foregroundStyle(TVTheme.gold)
            Text("这个地址格式（\(schemeDescription(url))）无法在 iOS 上直接播放。")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.8))
                .multilineTextAlignment(.center)
        }
        .padding(24)
    }

    private var episodePicker: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 86), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(Array(episodes.enumerated()), id: \.offset) { _, episode in
                        Button {
                            showEpisodes = false
                            Task { await playEpisode(episode.index) }
                        } label: {
                            Text(Self.displayName(episode, index: episode.index))
                                .font(.footnote)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 9)
                                .foregroundStyle(
                                    episode.index == episodeIndex ? Color.white : TVTheme.primaryText
                                )
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(episode.index == episodeIndex ? TVTheme.accent : TVTheme.card)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .navigationTitle("选集")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button("关闭") { showEpisodes = false }
                }
            }
        }
    }

    // MARK: 数据

    private var session: PlaySession? {
        if case .episode(let session) = mode { return session }
        return nil
    }

    private var currentSource: PlaySource? {
        guard let session, session.detail.playSources.indices.contains(sourceIndex) else { return nil }
        return session.detail.playSources[sourceIndex]
    }

    private var episodes: [Episode] {
        currentSource?.episodes ?? []
    }

    private var nextEpisode: Episode? {
        guard let session,
              session.detail.playSources.indices.contains(session.sourceIndex) else { return nil }
        let list = session.detail.playSources[session.sourceIndex].episodes
        guard episodeIndex + 1 < list.count else { return nil }
        return list[episodeIndex + 1]
    }

    // MARK: 播放

    private func start() {
        guard !started else { return }
        started = true
        configureAudioSession()
        if let info {
            apply(info: info)
        }
    }

    private func apply(info: PlayInfo) {
        self.info = info
        error = nil
        loading = false

        guard !Self.requiresWeb(info) else { return }
        guard !isBlockedScheme(info.url), let url = URL(string: info.url) else {
            error = "播放地址无效"
            return
        }

        var options: [String: Any] = [:]
        if !info.headers.isEmpty {
            options["AVURLAssetHTTPHeaderFieldsKey"] = info.headers
        }
        let asset = AVURLAsset(url: url, options: options.isEmpty ? nil : options)
        let item = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: item)
        player.automaticallyWaitsToMinimizeStalling = true

        installObservers(for: item)
        player.play()
    }

    private func playEpisode(_ index: Int) async {
        guard let session else { return }
        let sources = session.detail.playSources
        guard sources.indices.contains(session.sourceIndex) else { return }
        let source = sources[session.sourceIndex]
        guard source.episodes.indices.contains(index) else { return }

        loading = true
        do {
            let resolved = try await app.play(
                site: session.site,
                source: source,
                episode: source.episodes[index]
            )
            episodeIndex = index
            episodeText = Self.displayName(source.episodes[index], index: index)
            apply(info: resolved)
        } catch {
            loading = false
            self.error = (error as? TVBoxError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func installObservers(for item: AVPlayerItem) {
        removeObservers()

        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 5, preferredTimescale: 600),
            queue: .main
        ) { time in
            saveProgress(current: time.seconds, duration: item.duration.seconds)
        }

        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item,
            queue: .main
        ) { _ in
            Task { @MainActor in handleFinished() }
        }
    }

    private func handleFinished() {
        guard session != nil, let next = nextEpisode else { return }
        Task { await playEpisode(next.index) }
    }

    private func saveProgress(current: Double, duration: Double) {
        guard let session else { return }
        guard current.isFinite, duration.isFinite, duration > 30, current > 0 else { return }
        guard let source = currentSource,
              source.episodes.indices.contains(episodeIndex) else { return }
        app.recordWatch(
            site: session.site,
            summary: session.detail.summary,
            source: source,
            sourceIndex: sourceIndex,
            episode: source.episodes[episodeIndex],
            position: current,
            duration: duration
        )
    }

    private func stop() {
        if let session,
           let item = player.currentItem,
           let source = currentSource,
           source.episodes.indices.contains(episodeIndex) {
            let duration = item.duration.seconds
            let current = player.currentTime().seconds
            if duration.isFinite, duration > 30, current.isFinite, current > 0 {
                app.recordWatch(
                    site: session.site,
                    summary: session.detail.summary,
                    source: source,
                    sourceIndex: sourceIndex,
                    episode: source.episodes[episodeIndex],
                    position: current,
                    duration: duration
                )
            }
        }
        removeObservers()
        player.pause()
    }

    private func removeObservers() {
        if let timeObserver {
            player.removeTimeObserver(timeObserver)
            self.timeObserver = nil
        }
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
    }

    private func configureAudioSession() {
        #if os(iOS)
        let audio = AVAudioSession.sharedInstance()
        try? audio.setCategory(.playback, mode: .moviePlayback)
        try? audio.setActive(true)
        #endif
    }

    // MARK: 工具

    private func isBlockedScheme(_ url: String) -> Bool {
        let lower = url.lowercased()
        return lower.hasPrefix("rtmp://") || lower.hasPrefix("rtsp://")
    }

    private func schemeDescription(_ url: String) -> String {
        if url.lowercased().hasPrefix("rtmp") { return "RTMP" }
        if url.lowercased().hasPrefix("rtsp") { return "RTSP" }
        return "未知协议"
    }

    private static func requiresWeb(_ info: PlayInfo) -> Bool {
        if info.parser != nil { return true }
        return !PlayURLParser.isDirectMedia(info.url)
    }

    private static func episodeName(in session: PlaySession, index: Int) -> String {
        let sources = session.detail.playSources
        guard sources.indices.contains(session.sourceIndex) else { return "" }
        let list = sources[session.sourceIndex].episodes
        guard list.indices.contains(index) else { return "" }
        return displayName(list[index], index: index)
    }

    private static func displayName(_ episode: Episode, index: Int) -> String {
        let name = episode.name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "第 \(index + 1) 集" : name
    }
}

// MARK: - 播放器视图

#if os(iOS)
struct VideoSurface: UIViewControllerRepresentable {
    let player: AVPlayer
    var isLive: Bool

    func makeUIViewController(context: Context) -> AVPlayerViewController {
        let controller = AVPlayerViewController()
        controller.player = player
        controller.showsPlaybackControls = true
        controller.allowsPictureInPicturePlayback = true
        controller.canStartPictureInPictureAutomaticallyFromInline = true
        controller.videoGravity = .resizeAspect
        controller.updatesNowPlayingInfoCenter = true
        return controller
    }

    func updateUIViewController(_ controller: AVPlayerViewController, context: Context) {
        if controller.player !== player {
            controller.player = player
        }
    }
}
#else
struct VideoSurface: View {
    let player: AVPlayer
    var isLive: Bool

    var body: some View {
        VideoPlayer(player: player)
    }
}
#endif

// MARK: - 网页解析 / 嗅探兜底

public struct WebPlayerView: View {
    public let url: String

    public init(url: String) {
        self.url = url
    }

    public var body: some View {
        WebViewRepresentable(url: url)
            .background(Color.black)
    }
}

#if os(iOS)
struct WebViewRepresentable: UIViewRepresentable {
    let url: String

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.allowsPictureInPictureMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.isOpaque = false
        view.backgroundColor = .black
        view.scrollView.backgroundColor = .black
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard let target = URL(string: url) else { return }
        if view.url?.absoluteString != url {
            view.load(URLRequest(url: target))
        }
    }
}
#else
struct WebViewRepresentable: NSViewRepresentable {
    let url: String

    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView()
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        guard let target = URL(string: url) else { return }
        if view.url?.absoluteString != url {
            view.load(URLRequest(url: target))
        }
    }
}
#endif

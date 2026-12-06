import SwiftUI
import TVBoxCore

public struct DetailView: View {
    public let summary: VideoSummary

    @Environment(AppModel.self) private var app
    @Environment(\.horizontalSizeClass) private var sizeClass

    @State private var detail: VideoDetail?
    @State private var loading = true
    @State private var error: String?
    @State private var sourceIndex = 0
    @State private var expanded = false
    @State private var resolvingEpisode: Episode?
    @State private var session: PlaySession?
    @State private var showPlayer = false
    @State private var toast: String?

    public init(summary: VideoSummary) {
        self.summary = summary
    }

    private var wide: Bool { sizeClass == .regular }
    private var posterWidth: CGFloat { wide ? 168 : 118 }

    public var body: some View {
        ScrollView {
            Group {
                if loading && detail == nil {
                    LoadingStateView("正在加载详情…")
                } else if let error, detail == nil {
                    ErrorStateView(error) {
                        Task { await load() }
                    }
                } else if let detail {
                    content(detail)
                } else {
                    EmptyStateView(title: "没有详情")
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .background(TVTheme.groupedBackground)
        .navigationTitle(detail?.summary.name ?? summary.name)
        .inlineNavigationTitle()
        .task { await load() }
        .fullScreenModal(isPresented: $showPlayer) {
            if let session {
                PlayerView(mode: .episode(session))
                    .environment(app)
            }
        }
        .alert("无法播放", isPresented: Binding(
            get: { toast != nil },
            set: { if !$0 { toast = nil } }
        )) {
            Button("好", role: .cancel) { toast = nil }
        } message: {
            Text(toast ?? "")
        }
    }

    // MARK: 主内容

    private func content(_ detail: VideoDetail) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            header(detail)
            if !detail.content.isEmpty {
                synopsis(detail.content)
            }
            if !detail.director.isEmpty || !detail.actor.isEmpty {
                credits(detail)
            }
            playSection(detail)
        }
    }

    private func header(_ detail: VideoDetail) -> some View {
        HStack(alignment: .top, spacing: 14) {
            PosterFrame(width: posterWidth) {
                RemoteImage(url: detail.summary.pic ?? summary.pic)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(detail.summary.name)
                    .font(.title3.weight(.semibold))
                    .lineLimit(2)

                if !detail.summary.displaySubtitle.isEmpty {
                    Text(detail.summary.displaySubtitle)
                        .font(.footnote)
                        .foregroundStyle(TVTheme.secondaryText)
                }

                if let remarks = detail.summary.remarks, !remarks.isEmpty {
                    TagBadge(remarks)
                }

                Spacer(minLength: 4)

                HStack(spacing: 10) {
                    Button {
                        app.toggleFavorite(detail.summary)
                    } label: {
                        Label(
                            app.isFavorite(detail.summary) ? "已收藏" : "收藏",
                            systemImage: app.isFavorite(detail.summary) ? "heart.fill" : "heart"
                        )
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                    }
                    .buttonStyle(.bordered)
                    .tint(TVTheme.accent)

                    if let record = app.watchRecord(for: summary) {
                        Button {
                            resume(record, detail: detail)
                        } label: {
                            Label("续播 \(record.episodeName)", systemImage: "play.fill")
                                .font(.footnote.weight(.medium))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(TVTheme.accent)
                    }
                }
                .labelStyle(.titleAndIcon)
            }
        }
    }

    private func synopsis(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("简介")
                .font(.subheadline.weight(.semibold))
            Text(plain(text))
                .font(.footnote)
                .foregroundStyle(TVTheme.secondaryText)
                .lineLimit(expanded ? nil : 4)
            Button(expanded ? "收起" : "展开") {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
            }
            .font(.caption)
            .foregroundStyle(TVTheme.accent)
        }
    }

    private func credits(_ detail: VideoDetail) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if !detail.director.isEmpty {
                Text("导演：\(detail.director)")
            }
            if !detail.actor.isEmpty {
                Text("主演：\(detail.actor)")
            }
        }
        .font(.caption)
        .foregroundStyle(TVTheme.secondaryText)
    }

    // MARK: 线路与剧集

    @ViewBuilder
    private func playSection(_ detail: VideoDetail) -> some View {
        if detail.playSources.isEmpty {
            EmptyStateView(
                icon: "exclamationmark.slash",
                title: "没有可用的播放地址",
                message: "这个源可能失效了，换个站点或换一部片子试试。"
            )
        } else {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("线路")
                        .font(.subheadline.weight(.semibold))
                    Text("共 \(detail.playSources.count) 条")
                        .font(.caption)
                        .foregroundStyle(TVTheme.secondaryText)
                    Spacer()
                    if resolvingEpisode != nil {
                        ProgressView().controlSize(.small)
                    }
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(detail.playSources.enumerated()), id: \.offset) { index, source in
                            ChipButton(
                                title: sourceLabel(source, index: index),
                                isSelected: index == sourceIndex
                            ) {
                                guard index != sourceIndex else { return }
                                sourceIndex = index
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                let source = detail.playSources[min(sourceIndex, detail.playSources.count - 1)]
                episodeGrid(source: source, detail: detail)
            }
            .padding(.top, 4)
        }
    }

    private func sourceLabel(_ source: PlaySource, index: Int) -> String {
        let name = source.name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return "线路 \(index + 1)" }
        return name
    }

    private func episodeGrid(source: PlaySource, detail: VideoDetail) -> some View {
        let record = app.watchRecord(for: summary)
        let currentEpisode: Int? = {
            guard let record, record.sourceName == source.name else { return nil }
            return record.episodeIndex
        }()

        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: wide ? 92 : 74), spacing: 8)],
            alignment: .leading,
            spacing: 8
        ) {
            ForEach(Array(source.episodes.enumerated()), id: \.offset) { index, episode in
                let isCurrent = currentEpisode == episode.index
                let isResolving = resolvingEpisode?.index == episode.index
                Button {
                    play(episode, sourceIndex: sourceIndex, detail: detail)
                } label: {
                    HStack(spacing: 4) {
                        if isResolving {
                            ProgressView().controlSize(.mini)
                        }
                        Text(episodeLabel(episode, index: index))
                            .font(.footnote)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .foregroundStyle(isCurrent ? Color.white : TVTheme.primaryText)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(isCurrent ? TVTheme.accent : TVTheme.card)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func episodeLabel(_ episode: Episode, index: Int) -> String {
        let name = episode.name.trimmingCharacters(in: .whitespaces)
        if name.isEmpty { return "第 \(index + 1) 集" }
        return name
    }

    // MARK: 行为

    private func resume(_ record: WatchRecord, detail: VideoDetail) {
        let index = detail.playSources.firstIndex { $0.name == record.sourceName } ?? 0
        guard detail.playSources.indices.contains(index) else { return }
        let source = detail.playSources[index]
        let episodeIndex = source.episodes.firstIndex { $0.index == record.episodeIndex } ?? 0
        guard source.episodes.indices.contains(episodeIndex) else { return }
        play(source.episodes[episodeIndex], sourceIndex: index, detail: detail)
    }

    private func play(_ episode: Episode, sourceIndex: Int, detail: VideoDetail) {
        guard resolvingEpisode == nil else { return }
        guard detail.playSources.indices.contains(sourceIndex) else { return }
        let source = detail.playSources[sourceIndex]
        guard let site = site(for: detail) else {
            toast = "找不到视频所属的站点"
            return
        }

        resolvingEpisode = episode
        Task {
            defer { resolvingEpisode = nil }
            do {
                let info = try await app.play(site: site, source: source, episode: episode)
                session = PlaySession(
                    site: site,
                    detail: detail,
                    sourceIndex: sourceIndex,
                    episodeIndex: episode.index,
                    initialInfo: info
                )
                showPlayer = true
            } catch {
                toast = (error as? TVBoxError)?.errorDescription ?? error.localizedDescription
            }
        }
    }

    private func site(for detail: VideoDetail) -> Site? {
        let key = detail.summary.siteKey ?? summary.siteKey
        if let key, let match = app.sites.first(where: { $0.key == key }) {
            return match
        }
        return app.activeSite
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let loaded = try await app.detail(for: summary)
            detail = loaded
            if let record = app.watchRecord(for: summary),
               let index = loaded.playSources.firstIndex(where: { $0.name == record.sourceName }) {
                sourceIndex = index
            }
            error = nil
        } catch {
            self.error = (error as? TVBoxError)?.errorDescription ?? error.localizedDescription
        }
    }
}

private func plain(_ text: String) -> String {
    text
        .replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: .regularExpression)
        .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        .replacingOccurrences(of: "&nbsp;", with: " ")
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

import SwiftUI
import TVBoxCore

public struct LiveView: View {
    @Environment(AppModel.self) private var app

    @State private var channel: LiveChannel?
    @State private var showPlayer = false

    public init() {}

    public var body: some View {
        NavigationStack {
            Group {
                if app.liveLoading && app.liveChannels.isEmpty {
                    LoadingStateView("正在加载直播源…")
                } else if app.liveChannels.isEmpty {
                    liveEmpty
                } else {
                    channelList
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(TVTheme.groupedBackground)
            .navigationTitle("直播")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button {
                        Task { await app.reloadLive() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .disabled(app.liveLoading)
                }
            }
            .task { await app.loadLiveIfNeeded() }
            .fullScreenModal(isPresented: $showPlayer) {
                if let channel {
                    PlayerView(mode: .live(channel))
                        .environment(app)
                }
            }
        }
    }

    private var liveEmpty: some View {
        VStack(spacing: 14) {
            EmptyStateView(
                icon: "tv",
                title: "还没有直播频道",
                message: app.liveError ?? "配置里没有直播源，或直播列表还没加载。"
            )
            Button {
                Task { await app.reloadLive() }
            } label: {
                Label("重新加载", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.medium))
            }
            .buttonStyle(.borderedProminent)
            .tint(TVTheme.accent)
        }
    }

    private var channelList: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                ForEach(app.liveGroups, id: \.group) { section in
                    VStack(alignment: .leading, spacing: 10) {
                        SectionHeader(section.group, subtitle: "\(section.channels.count) 个频道")
                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 104), spacing: 10, alignment: .top)],
                            alignment: .leading,
                            spacing: 12
                        ) {
                            ForEach(section.channels) { item in
                                channelTile(item)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private func channelTile(_ item: LiveChannel) -> some View {
        Button {
            channel = item
            showPlayer = true
        } label: {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(TVTheme.card)
                    if let logo = item.logo, !logo.isEmpty {
                        RemoteImage(url: logo, contentMode: .fit)
                            .padding(10)
                    } else {
                        Text(String(item.name.prefix(2)))
                            .font(.headline)
                            .foregroundStyle(TVTheme.secondaryText)
                    }
                }
                .frame(height: 62)

                Text(item.name)
                    .font(.caption)
                    .foregroundStyle(TVTheme.primaryText)
                    .lineLimit(1)
            }
        }
        .buttonStyle(.plain)
    }
}

import SwiftUI
import TVBoxCore

public struct LibraryView: View {
    @Environment(AppModel.self) private var app
    @State private var tab = 0

    public init() {}

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $tab) {
                    Text("收藏").tag(0)
                    Text("历史").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                Group {
                    if tab == 0 {
                        favoritesView
                    } else {
                        historyView
                    }
                }
            }
            .background(TVTheme.groupedBackground)
            .navigationTitle("我的")
            .inlineNavigationTitle()
            .videoNavigationDestinations()
        }
    }

    @ViewBuilder
    private var favoritesView: some View {
        if app.favorites.isEmpty {
            EmptyStateView(
                icon: "heart",
                title: "还没有收藏",
                message: "在详情页点一下收藏，片子就会出现在这里。"
            )
            .frame(maxHeight: .infinity)
        } else {
            ScrollView {
                VideoGrid(items: app.favorites.map(\.video))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
            }
        }
    }

    @ViewBuilder
    private var historyView: some View {
        if app.history.isEmpty {
            EmptyStateView(
                icon: "clock",
                title: "还没有观看记录",
                message: "看过的片子会自动记录进度，下次可以从这里续播。"
            )
            .frame(maxHeight: .infinity)
        } else {
            List {
                ForEach(app.history) { record in
                    NavigationLink(value: record.video) {
                        historyRow(record)
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            app.removeHistory(record)
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    }
                }
            }
            .groupedListStyle()
        }
    }

    private func historyRow(_ record: WatchRecord) -> some View {
        HStack(spacing: 12) {
            PosterFrame(width: 58) {
                RemoteImage(url: record.video.pic)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text(record.video.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)

                Text("\(record.episodeName) · \(record.siteName)")
                    .font(.caption)
                    .foregroundStyle(TVTheme.secondaryText)
                    .lineLimit(1)

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(TVTheme.separator.opacity(0.4))
                        Capsule()
                            .fill(TVTheme.accent)
                            .frame(width: geo.size.width * CGFloat(record.progress))
                    }
                }
                .frame(height: 3)
                .padding(.trailing, 12)
            }
        }
        .padding(.vertical, 4)
    }
}

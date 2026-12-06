import SwiftUI
import TVBoxCore

public struct HomeView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.selectedTab) private var selectedTab

    @State private var categories: [TVBoxCore.Category] = []
    @State private var items: [VideoSummary] = []
    @State private var loading = false
    @State private var error: String?
    @State private var showSearch = false

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if let site = app.activeSite {
                        siteContent(site)
                    } else {
                        welcome
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(TVTheme.groupedBackground)
            .navigationTitle("影视仓")
            .inlineNavigationTitle()
            .toolbar {
                if let site = app.activeSite {
                    ToolbarItem(placement: .automatic) {
                        siteMenu(site)
                    }
                }
                ToolbarItem(placement: .automatic) {
                    Button {
                        showSearch = true
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    .disabled(app.sites.isEmpty)
                }
            }
            .refreshable {
                if let site = app.activeSite { await load(site) }
            }
            .sheet(isPresented: $showSearch) {
                SearchView()
            }
            .videoNavigationDestinations()
        }
        .task(id: app.activeSite?.key) {
            if let site = app.activeSite { await load(site) }
        }
    }

    // MARK: 内容

    @ViewBuilder
    private func siteContent(_ site: Site) -> some View {
        if !app.history.isEmpty {
            continueSection
        }

        if loading && items.isEmpty {
            LoadingStateView("正在加载 \(site.name)…")
        } else if let error, items.isEmpty {
            ErrorStateView(error) {
                Task { await load(site) }
            }
        } else {
            if !categories.isEmpty {
                categoryRow(site)
            }

            if items.isEmpty {
                EmptyStateView(
                    icon: "film",
                    title: "这个源暂时没有内容",
                    message: "换一个站点，或在设置里检查配置是否可用。"
                )
            } else {
                SectionHeader("最新更新", subtitle: site.name)
                VideoGrid(items: items)
            }
        }
    }

    private func categoryRow(_ site: Site) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(categories) { category in
                    NavigationLink {
                        CategoryView(site: site, category: category)
                    } label: {
                        Text(category.name)
                            .font(.subheadline)
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .foregroundStyle(TVTheme.primaryText)
                            .background(Capsule().fill(TVTheme.card))
                            .overlay(
                                Capsule().strokeBorder(TVTheme.separator.opacity(0.6), lineWidth: 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var continueSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader("继续观看")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(app.history.prefix(10)) { record in
                        NavigationLink(value: record.video) {
                            VStack(alignment: .leading, spacing: 6) {
                                PosterFrame(width: 108) {
                                    RemoteImage(url: record.video.pic)
                                }
                                .overlay(alignment: .bottom) {
                                    GeometryReader { geo in
                                        ZStack(alignment: .leading) {
                                            Color.black.opacity(0.45)
                                            TVTheme.accent
                                                .frame(width: geo.size.width * CGFloat(record.progress))
                                        }
                                    }
                                    .frame(height: 3)
                                }
                                Text(record.video.name)
                                    .font(.caption)
                                    .foregroundStyle(TVTheme.primaryText)
                                    .lineLimit(1)
                                    .frame(width: 108, alignment: .leading)
                                Text(record.episodeName)
                                    .font(.caption2)
                                    .foregroundStyle(TVTheme.secondaryText)
                                    .lineLimit(1)
                                    .frame(width: 108, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer().frame(height: 24)
            HStack(spacing: 10) {
                Image(systemName: "play.tv.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(TVTheme.accent)
                Text("欢迎使用影视仓")
                    .font(.title2.weight(.semibold))
            }
            Text("先导入一份配置，就能浏览所有可用站点、搜索、观看直播。")
                .font(.subheadline)
                .foregroundStyle(TVTheme.secondaryText)

            VStack(alignment: .leading, spacing: 8) {
                Label("支持苹果 CMS 直连源（JSON / XML）", systemImage: "checkmark.circle")
                Label("支持 drpy 写的 JS 蜘蛛源", systemImage: "checkmark.circle")
                Label("直播支持 txt / m3u 播放列表", systemImage: "checkmark.circle")
            }
            .font(.footnote)
            .foregroundStyle(TVTheme.secondaryText)

            Button {
                selectedTab.wrappedValue = 3
            } label: {
                Label("去设置导入配置", systemImage: "gearshape")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(TVTheme.accent)
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func siteMenu(_ site: Site) -> some View {
        Menu {
            ForEach(app.sites) { candidate in
                Button {
                    app.selectSite(candidate)
                } label: {
                    Label(
                        candidate.name,
                        systemImage: candidate.key == site.key ? "checkmark.circle.fill" : "circle"
                    )
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text(site.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2)
            }
            .foregroundStyle(TVTheme.accent)
        }
    }

    // MARK: 加载

    private func load(_ site: Site) async {
        loading = true
        error = nil
        defer { loading = false }

        do {
            let cats = try await app.categories(for: site)
            categories = cats

            guard let first = cats.first else {
                items = []
                if cats.isEmpty {
                    error = "该源没有返回分类，可能接口不可用"
                }
                return
            }

            let page = try await app.list(for: site, category: first.id, page: 1)
            items = page.items
            if items.isEmpty {
                error = "该源暂时没有内容"
            }
        } catch {
            self.error = (error as? TVBoxError)?.errorDescription ?? error.localizedDescription
            items = []
            categories = []
        }
    }
}

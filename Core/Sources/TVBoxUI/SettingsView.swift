import SwiftUI
import TVBoxCore

public struct SettingsView: View {
    @Environment(AppModel.self) private var app

    @State private var urlText = ""
    @State private var loaded = false
    @State private var showClearConfirm = false

    public init() {}

    public var body: some View {
        NavigationStack {
            Form {
                configSection
                if !app.sites.isEmpty { sitesSection }
                dataSection
                aboutSection
            }
            .groupedListStyle()
            .navigationTitle("设置")
            .inlineNavigationTitle()
            .onAppear {
                guard !loaded else { return }
                urlText = app.configURL
                loaded = true
            }
        }
    }

    // MARK: 配置

    private var configSection: some View {
        Section {
            TextField("https://…/config.json", text: $urlText)
                .noAutoCapitalization()
                .noAutocorrection()

            Button {
                Task { await app.loadConfig(urlString: urlText) }
            } label: {
                HStack {
                    if app.phase.isLoading {
                        ProgressView().controlSize(.small)
                    }
                    Text(app.phase.isLoading ? "正在加载…" : "加载配置")
                }
            }
            .disabled(urlText.trimmingCharacters(in: .whitespaces).isEmpty || app.phase.isLoading)

            if let updated = app.configUpdatedAt {
                LabeledContent("最近更新") {
                    Text(updated, style: .date)
                        .foregroundStyle(TVTheme.secondaryText)
                }
            }

            if let error = app.phase.errorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } header: {
            Text("配置源")
        } footer: {
            Text("支持影视仓 / TVBox 的配置格式：站点、直播、解析接口都会自动识别。")
        }
    }

    // MARK: 站点

    private var sitesSection: some View {
        Section {
            ForEach(app.sites) { site in
                Button {
                    app.selectSite(site)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: site.kind == .cms ? "network" : "curlybraces")
                            .frame(width: 20)
                            .foregroundStyle(TVTheme.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(site.name)
                                .foregroundStyle(TVTheme.primaryText)
                                .lineLimit(1)
                            Text(site.kind == .cms ? "CMS 直连" : "JS 蜘蛛")
                                .font(.caption2)
                                .foregroundStyle(TVTheme.secondaryText)
                        }
                        Spacer()
                        if app.activeSite?.key == site.key {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(TVTheme.accent)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        } header: {
            Text("可用站点（\(app.sites.count)）")
        } footer: {
            if app.unsupportedSiteCount > 0 {
                Text("另有 \(app.unsupportedSiteCount) 个站点依赖 Android jar / csp 守卫类，iOS 无法运行，已自动隐藏。")
            }
        }
    }

    // MARK: 数据

    private var dataSection: some View {
        Section("数据") {
            Button("清空观看历史", role: .destructive) {
                app.clearHistory()
            }
            .disabled(app.history.isEmpty)

            Button("清空收藏", role: .destructive) {
                for record in app.favorites {
                    app.removeFavorite(record)
                }
            }
            .disabled(app.favorites.isEmpty)

            Button("移除配置文件", role: .destructive) {
                showClearConfirm = true
            }
            .disabled(app.sites.isEmpty && app.configURL.isEmpty)
        }
        .confirmationDialog("确定移除当前配置？", isPresented: $showClearConfirm) {
            Button("移除", role: .destructive) {
                app.clearConfig()
                urlText = ""
            }
        }
    }

    // MARK: 关于

    private var aboutSection: some View {
        Section {
            LabeledContent("版本") {
                Text("1.0.0 (MVP)")
                    .foregroundStyle(TVTheme.secondaryText)
            }
            LabeledContent("内核") {
                Text("TVBoxCore · CMS + drpy JS")
                    .foregroundStyle(TVTheme.secondaryText)
            }
        } header: {
            Text("关于")
        } footer: {
            Text("""
            本应用是 TVBox 配置格式的原生 iOS 客户端，不内置任何影视内容。 \
            影视仓私有的 jar / csp 源无法在 iOS 运行；请优先使用 CMS 直连与 JS 蜘蛛源。
            """)
        }
    }
}

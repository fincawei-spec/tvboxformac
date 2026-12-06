import SwiftUI
import TVBoxCore

/// 多站聚合搜索：每个站点并行查询，先回来的先显示。
public struct SearchView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var query = ""
    @State private var results: [AppModel.SiteSearchResult] = []
    @State private var searching = false
    @State private var didSearch = false
    @State private var elapsed = 0

    @FocusState private var focused: Bool

    public init() {}

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    searchBar

                    if didSearch && results.isEmpty && searching {
                        LoadingStateView("正在搜索 \(app.sites.count) 个站点…")
                    } else if didSearch && results.isEmpty && !searching {
                        EmptyStateView(
                            icon: "magnifyingglass",
                            title: "没有找到「\(query)」",
                            message: "换个关键词，或在设置里启用更多站点。"
                        )
                    } else if !didSearch {
                        EmptyStateView(
                            icon: "sparkle.magnifyingglass",
                            title: "搜索全部站点",
                            message: "输入片名或演员名，结果会按站点分组显示。"
                        )
                    } else {
                        ForEach(results) { result in
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 6) {
                                    Text(result.site.name)
                                        .font(.subheadline.weight(.semibold))
                                    Text("\(result.items.count) 条")
                                        .font(.caption)
                                        .foregroundStyle(TVTheme.secondaryText)
                                    Spacer()
                                    if searching {
                                        ProgressView().controlSize(.mini)
                                    }
                                }
                                VideoGrid(items: result.items, minWidth: 104)
                            }
                            Divider()
                        }

                        if searching {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("搜索中…")
                                    .font(.footnote)
                                    .foregroundStyle(TVTheme.secondaryText)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 24)
            }
            .background(TVTheme.groupedBackground)
            .navigationTitle("搜索")
            .inlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button("关闭") { dismiss() }
                }
            }
            .videoNavigationDestinations()
        }
        .onAppear { focused = true }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(TVTheme.secondaryText)
            TextField("片名 / 演员 / 拼音首字母", text: $query)
                .focused($focused)
                .noAutoCapitalization()
                .noAutocorrection()
                .submitLabel(.search)
                .onSubmit { startSearch() }
            if !query.isEmpty {
                Button {
                    query = ""
                    results = []
                    didSearch = false
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(TVTheme.tertiaryText)
                }
                .buttonStyle(.plain)
            }
            Button("搜索") { startSearch() }
                .font(.subheadline.weight(.medium))
                .disabled(query.trimmingCharacters(in: .whitespaces).isEmpty || searching)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(TVTheme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.top, 8)
    }

    private func startSearch() {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        focused = false
        didSearch = true
        searching = true
        results = []

        Task {
            let final = await app.search(keyword: text) { partial in
                if !results.contains(where: { $0.site.key == partial.site.key }) {
                    results.append(partial)
                }
            }
            results = final
            searching = false
        }
    }
}

import SwiftUI
import TVBoxCore

public struct CategoryView: View {
    public let site: Site
    public let category: TVBoxCore.Category

    @Environment(AppModel.self) private var app

    @State private var items: [VideoSummary] = []
    @State private var page = 0
    @State private var pageCount = 1
    @State private var loading = false
    @State private var error: String?

    public init(site: Site, category: TVBoxCore.Category) {
        self.site = site
        self.category = category
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if items.isEmpty, loading {
                    LoadingStateView("正在加载 \(category.name)…")
                } else if let error, items.isEmpty {
                    ErrorStateView(error) {
                        Task { await load(reset: true) }
                    }
                } else if items.isEmpty {
                    EmptyStateView(title: "这个分类还没有内容")
                } else {
                    VideoGrid(items: items)

                    if page < pageCount {
                        HStack {
                            Spacer()
                            if loading {
                                ProgressView().controlSize(.small)
                            } else {
                                Button("加载更多") {
                                    Task { await load(reset: false) }
                                }
                                .font(.footnote)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 12)
                        .onAppear {
                            Task { await load(reset: false) }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(TVTheme.groupedBackground)
        .navigationTitle(category.name)
        .inlineNavigationTitle()
        .task { await load(reset: true) }
        .refreshable { await load(reset: true) }
    }

    private func load(reset: Bool) async {
        guard !loading else { return }
        if !reset, page >= pageCount { return }
        loading = true
        defer { loading = false }

        do {
            let next = reset ? 1 : page + 1
            let result = try await app.list(for: site, category: category.id, page: next)
            if reset {
                items = result.items
            } else {
                let existing = Set(items.map(\.id))
                items.append(contentsOf: result.items.filter { !existing.contains($0.id) })
            }
            page = result.page
            pageCount = max(result.pageCount, result.page)
            error = nil
        } catch {
            self.error = (error as? TVBoxError)?.errorDescription ?? error.localizedDescription
        }
    }
}

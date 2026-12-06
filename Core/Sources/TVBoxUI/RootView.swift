import SwiftUI
import TVBoxCore

struct SelectedTabKey: EnvironmentKey {
    static let defaultValue: Binding<Int> = .constant(0)
}

public extension EnvironmentValues {
    var selectedTab: Binding<Int> {
        get { self[SelectedTabKey.self] }
        set { self[SelectedTabKey.self] = newValue }
    }
}

/// 四个主入口：首页、直播、收藏、设置。
public struct RootView: View {
    @Environment(AppModel.self) private var app
    @State private var selection = 0

    public init() {}

    public var body: some View {
        TabView(selection: $selection) {
            HomeView()
                .tabItem { Label("首页", systemImage: "house.fill") }
                .tag(0)

            LiveView()
                .tabItem { Label("直播", systemImage: "tv.fill") }
                .tag(1)

            LibraryView()
                .tabItem { Label("收藏", systemImage: "bookmark.fill") }
                .tag(2)

            SettingsView()
                .tabItem { Label("设置", systemImage: "gearshape.fill") }
                .tag(3)
        }
        .tint(TVTheme.accent)
        .environment(\.selectedTab, $selection)
    }
}

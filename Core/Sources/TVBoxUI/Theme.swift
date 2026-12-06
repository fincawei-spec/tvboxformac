import SwiftUI

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// 全局视觉基调：深色卡片 + 橙红主色，接近影视仓的观感。
public enum TVTheme {
    /// 主色（按钮、选中态、强调）。
    public static let accent = Color(red: 0.98, green: 0.36, blue: 0.21)
    /// 次要强调色（评分、会员角标一类）。
    public static let gold = Color(red: 0.97, green: 0.72, blue: 0.28)

    public static let corner: CGFloat = 12
    public static let posterRatio: CGFloat = 2.0 / 3.0

    // MARK: 系统色

    public static var background: Color {
        #if os(iOS)
        Color(uiColor: .systemBackground)
        #else
        Color(nsColor: .windowBackgroundColor)
        #endif
    }

    public static var groupedBackground: Color {
        #if os(iOS)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color(nsColor: .underPageBackgroundColor)
        #endif
    }

    public static var card: Color {
        #if os(iOS)
        Color(uiColor: .secondarySystemBackground)
        #else
        Color(nsColor: .controlBackgroundColor)
        #endif
    }

    public static var cardElevated: Color {
        #if os(iOS)
        Color(uiColor: .tertiarySystemBackground)
        #else
        Color(nsColor: .unemphasizedSelectedContentBackgroundColor)
        #endif
    }

    public static var separator: Color {
        #if os(iOS)
        Color(uiColor: .separator)
        #else
        Color(nsColor: .separatorColor)
        #endif
    }

    public static var primaryText: Color {
        #if os(iOS)
        Color(uiColor: .label)
        #else
        Color(nsColor: .labelColor)
        #endif
    }

    public static var secondaryText: Color {
        #if os(iOS)
        Color(uiColor: .secondaryLabel)
        #else
        Color(nsColor: .secondaryLabelColor)
        #endif
    }

    public static var tertiaryText: Color {
        #if os(iOS)
        Color(uiColor: .tertiaryLabel)
        #else
        Color(nsColor: .tertiaryLabelColor)
        #endif
    }

    /// 播放器区域固定深色，和系统外观无关。
    public static let playerBackground = Color.black

    public static var placeholderGradient: LinearGradient {
        LinearGradient(
            colors: [Color.white.opacity(0.10), Color.black.opacity(0.28)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }
}

// MARK: - 平台差异的小工具

public extension View {
    /// iOS 用行内标题；macOS 没有这个概念。
    @ViewBuilder
    func inlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }

    /// 设置中常用的分组列表样式。
    @ViewBuilder
    func groupedListStyle() -> some View {
        #if os(iOS)
        listStyle(.insetGrouped)
        #else
        listStyle(.inset)
        #endif
    }

    /// iPad/iPhone 上全屏，macOS 上退化为 sheet。
    @ViewBuilder
    func fullScreenModal<Content: View>(
        isPresented: Binding<Bool>,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        #if os(iOS)
        fullScreenCover(isPresented: isPresented, content: content)
        #else
        sheet(isPresented: isPresented, content: content)
        #endif
    }

    @ViewBuilder
    func noAutoCapitalization() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never)
        #else
        self
        #endif
    }

    @ViewBuilder
    func noAutocorrection() -> some View {
        #if os(iOS)
        autocorrectionDisabled()
        #else
        self
        #endif
    }
}

public extension Image {
    init(platformImage: PlatformImage) {
        #if os(iOS)
        self.init(uiImage: platformImage)
        #else
        self.init(nsImage: platformImage)
        #endif
    }
}

#if os(iOS)
public typealias PlatformImage = UIImage
#elseif os(macOS)
public typealias PlatformImage = NSImage
#endif

// MARK: - 卡片外观

public struct CardBackground: ViewModifier {
    var padding: CGFloat
    var radius: CGFloat

    public func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(TVTheme.card, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

public extension View {
    func cardStyle(padding: CGFloat = 12, radius: CGFloat = TVTheme.corner) -> some View {
        modifier(CardBackground(padding: padding, radius: radius))
    }
}

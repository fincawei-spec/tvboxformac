import SwiftUI
import TVBoxCore

// MARK: - 通用按钮 / 标签

public struct ChipButton: View {
    public let title: String
    public var isSelected: Bool
    public var action: () -> Void

    public init(title: String, isSelected: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.isSelected = isSelected
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(isSelected ? .semibold : .regular))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .foregroundStyle(isSelected ? Color.white : TVTheme.primaryText)
                .background(
                    Capsule().fill(isSelected ? TVTheme.accent : TVTheme.card)
                )
                .overlay(
                    Capsule().strokeBorder(
                        isSelected ? Color.clear : TVTheme.separator.opacity(0.6),
                        lineWidth: 1
                    )
                )
        }
        .buttonStyle(.plain)
    }
}

public struct TagBadge: View {
    public let text: String
    public var color: Color

    public init(_ text: String, color: Color = TVTheme.accent) {
        self.text = text
        self.color = color
    }

    public var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

public struct SectionHeader: View {
    public let title: String
    public var subtitle: String?
    public var trailing: AnyView?

    public init(_ title: String, subtitle: String? = nil, trailing: AnyView? = nil) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    public var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.headline)
            if let subtitle {
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(TVTheme.secondaryText)
            }
            Spacer()
            trailing
        }
    }
}

// MARK: - 海报卡片

public struct PosterTile: View {
    public let item: VideoSummary
    public var showSubtitle: Bool = true

    public init(item: VideoSummary, showSubtitle: Bool = true) {
        self.item = item
        self.showSubtitle = showSubtitle
    }

    public var body: some View {
        NavigationLink(value: item) {
            VStack(alignment: .leading, spacing: 6) {
                PosterFrame {
                    RemoteImage(url: item.pic)
                }
                .overlay(alignment: .topTrailing) {
                    if let remarks = item.remarks, !remarks.isEmpty {
                        Text(remarks)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.55), in: Capsule())
                            .padding(6)
                    }
                }

                Text(item.name)
                    .font(.subheadline)
                    .foregroundStyle(TVTheme.primaryText)
                    .lineLimit(1)

                if showSubtitle, !item.displaySubtitle.isEmpty {
                    Text(item.displaySubtitle)
                        .font(.caption2)
                        .foregroundStyle(TVTheme.secondaryText)
                        .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

public struct VideoGrid: View {
    public let items: [VideoSummary]
    public var minWidth: CGFloat

    public init(items: [VideoSummary], minWidth: CGFloat = 104) {
        self.items = items
        self.minWidth = minWidth
    }

    public var body: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: minWidth), spacing: 12, alignment: .top)],
            alignment: .leading,
            spacing: 16
        ) {
            ForEach(items) { item in
                PosterTile(item: item)
            }
        }
    }
}

// MARK: - 状态页

public struct LoadingStateView: View {
    public let text: String

    public init(_ text: String = "加载中…") {
        self.text = text
    }

    public var body: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text(text)
                .font(.footnote)
                .foregroundStyle(TVTheme.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

public struct ErrorStateView: View {
    public let message: String
    public var retry: (() -> Void)?

    public init(_ message: String, retry: (() -> Void)? = nil) {
        self.message = message
        self.retry = retry
    }

    public var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .font(.largeTitle)
                .foregroundStyle(TVTheme.gold)
            Text(message)
                .font(.footnote)
                .foregroundStyle(TVTheme.secondaryText)
                .multilineTextAlignment(.center)
            if let retry {
                Button("重试", action: retry)
                    .buttonStyle(.borderedProminent)
                    .tint(TVTheme.accent)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 24)
    }
}

public struct EmptyStateView: View {
    public let icon: String
    public let title: String
    public var message: String?

    public init(icon: String = "tray", title: String, message: String? = nil) {
        self.icon = icon
        self.title = title
        self.message = message
    }

    public var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(TVTheme.tertiaryText)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(TVTheme.secondaryText)
            if let message {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(TVTheme.tertiaryText)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
        .padding(.horizontal, 24)
    }
}

// MARK: - 导航

public extension View {
    /// 为承载视频列表的 NavigationStack 注册详情页。
    func videoNavigationDestinations() -> some View {
        navigationDestination(for: VideoSummary.self) { summary in
            DetailView(summary: summary)
        }
    }
}

// MARK: - 尺寸

public enum TVLayout {
    public static func posterMinWidth(for width: CGFloat) -> CGFloat {
        if width >= 900 { return 140 }
        if width >= 700 { return 124 }
        return 104
    }
}

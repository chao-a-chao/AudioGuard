import SwiftUI

// MARK: - 设计令牌

/// 面板统一的设计令牌：颜色、间距、字号、圆角、动效。
/// 目标是苹果风「控制中心」质感：大留白、弱分割线、克制的色彩、清晰的视觉重心。
enum AG {
    // 面板尺寸
    static let panelWidth: CGFloat = 380

    // 间距节奏（基于 4pt 网格）
    enum Spacing {
        static let xs: CGFloat = 2
        static let sm: CGFloat = 4
        static let md: CGFloat = 8
        static let lg: CGFloat = 12
        static let xl: CGFloat = 16
        static let xxl: CGFloat = 22
        static let section: CGFloat = 18
    }

    // 圆角
    enum Radius {
        static let card: CGFloat = 14
        static let control: CGFloat = 10
        static let chip: CGFloat = 7
        static let icon: CGFloat = 8
        static let badge: CGFloat = 5
    }

    // 字号
    enum Font {
        static let sectionLabel = SwiftUI.Font.system(size: 11, weight: .semibold)
        static let title = SwiftUI.Font.system(size: 13.5, weight: .semibold)
        static let body = SwiftUI.Font.system(size: 13, weight: .regular)
        static let bodyEmphasis = SwiftUI.Font.system(size: 13, weight: .medium)
        static let caption = SwiftUI.Font.system(size: 11.5, weight: .regular)
        static let captionEmphasis = SwiftUI.Font.system(size: 11.5, weight: .medium)
        static let micro = SwiftUI.Font.system(size: 10.5, weight: .medium)
        static let hero = SwiftUI.Font.system(size: 15, weight: .semibold)
    }

    // 语义色（跟随系统深浅色自适应）
    enum Palette {
        /// 主强调色：系统蓝
        static let accent = Color.accentColor

        /// 卡片底色：极低对比的填充，配合细描边形成"悬浮卡片"质感
        static func card(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.72)
        }

        /// 卡片描边：上边缘略亮，模拟受光
        static func cardStroke(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.055)
        }

        /// 嵌入层（输入输出两行所在的凹陷区）
        static func inset(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.black.opacity(0.22) : Color.black.opacity(0.028)
        }

        /// 分割线
        static func hairline(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.white.opacity(0.075) : Color.black.opacity(0.065)
        }

        /// 次级文字
        static func secondary(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.white.opacity(0.55) : Color.black.opacity(0.48)
        }

        /// 三级文字 / 辅助说明
        static func tertiary(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.white.opacity(0.36) : Color.black.opacity(0.34)
        }

        /// 设备类型徽标底色
        static func chip(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.045)
        }

        /// 悬停高亮
        static func hover(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.035)
        }

        /// 设备图标的中性色（未激活设备用，克制不抢焦点）
        static func iconNeutral(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.white.opacity(0.52) : Color.black.opacity(0.42)
        }

        /// 设备图标底色（未激活设备用）
        static func iconNeutralFill(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.white.opacity(0.09) : Color.black.opacity(0.05)
        }

        /// 警告态底色
        static func warningFill(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.orange.opacity(0.16) : Color.orange.opacity(0.10)
        }

        /// 成功态底色
        static func successFill(_ scheme: ColorScheme) -> Color {
            scheme == .dark ? Color.green.opacity(0.22) : Color.green.opacity(0.10)
        }
    }

    // 设备类别配色（用于图标底色，营造层次而不喧宾夺主）
    enum Accent {
        static let output = Color.blue
        static let input = Color.green
        static let headset = Color.indigo
        static let speaker = Color.orange
        static let display = Color.purple
        static let virtual = Color.teal
        static let neutral = Color.gray
    }
}

// MARK: - 通用修饰器

extension View {
    /// 统一卡片容器：填充 + 细描边 + 连续圆角
    func agCard(_ scheme: ColorScheme, radius: CGFloat = AG.Radius.card, fill: Color? = nil) -> some View {
        self
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(fill ?? AG.Palette.card(scheme))
            )
            .overlay(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(AG.Palette.cardStroke(scheme), lineWidth: 0.5)
            )
    }

    /// 分组小标题：全大写风格的小号标签 + 上方留白
    func agSectionLabel(_ scheme: ColorScheme) -> some View {
        self
            .font(AG.Font.sectionLabel)
            .foregroundStyle(AG.Palette.secondary(scheme))
            .textCase(.uppercase)
            .kerning(0.4)
    }
}

// MARK: - 悬停状态容器

/// 本机只有命令行工具链，没有 SwiftUI 宏插件，不能用 @State，用 ObservableObject 承载悬停状态
final class HoverModel: ObservableObject {
    @Published var hovering = false
}

/// 通用悬停容器：把 hover 状态暴露给内容构建
struct HoverContainer<Content: View>: View {
    @ViewBuilder var content: (Bool) -> Content
    @StateObject private var hover = HoverModel()

    var body: some View {
        content(hover.hovering)
            .onHover { hover.hovering = $0 }
    }
}

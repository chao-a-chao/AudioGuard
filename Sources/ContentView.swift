import CoreAudio
import SwiftUI

// MARK: - 根视图

struct ContentView: View {
    @ObservedObject var model: AppDelegate
    @Environment(\.colorScheme) private var scheme

    /// 离屏渲染预览时置为 false：ImageRenderer 不渲染 ScrollView 内容
    var scrollable: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if scrollable {
                ScrollView {
                    contentStack
                }
                .scrollIndicators(.never)
            } else {
                contentStack
            }

            toolbarSection
        }
        .frame(width: AG.panelWidth)
        .background(Color.clear)
    }

    private var contentStack: some View {
        VStack(alignment: .leading, spacing: AG.Spacing.section) {
            statusSection
            devicesSection
            rulesSection
        }
        .padding(.horizontal, AG.Spacing.xl)
        .padding(.top, AG.Spacing.lg)
        .padding(.bottom, AG.Spacing.md)
    }

    // MARK: 顶部：当前状态仪表盘

    private var statusSection: some View {
        VStack(alignment: .leading, spacing: AG.Spacing.md) {
            HStack(spacing: AG.Spacing.sm) {
                Image(systemName: "waveform.badge.plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AG.Palette.secondary(scheme))
                Text("当前状态")
                    .agSectionLabel(scheme)
                Spacer(minLength: AG.Spacing.sm)
                statusBadge
            }

            // 输入 / 输出 路径卡：用一条视觉连线表达「是否同源」
            VStack(spacing: 0) {
                deviceLane(
                    kind: "输出",
                    symbol: "speaker.wave.2.fill",
                    accent: AG.Accent.output,
                    device: model.outputDevice
                )

                if model.isMismatch {
                    // 不同源：用虚线 + 提示条表达「错位」
                    HStack(spacing: AG.Spacing.sm) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(Color.orange)
                        Text("输入与输出不是同一设备")
                            .font(AG.Font.micro)
                            .foregroundStyle(Color.orange)
                        Spacer(minLength: AG.Spacing.sm)
                        Button {
                            model.fixMismatch()
                        } label: {
                            Text("立即对齐")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 3.5)
                                .background(Capsule().fill(Color.orange.gradient))
                        }
                        .buttonStyle(.plain)
                        .help("把输入设备对齐到当前输出设备")
                    }
                    .padding(.horizontal, AG.Spacing.lg)
                    .padding(.vertical, 6)
                    .background(AG.Palette.warningFill(scheme))
                } else {
                    // 同源：一枚简洁的对齐状态标识
                    HStack(spacing: AG.Spacing.sm) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(Color.green)
                        Text("输入输出已锁定为同一设备")
                            .font(AG.Font.micro)
                            .foregroundStyle(AG.Palette.secondary(scheme))
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, AG.Spacing.lg)
                    .padding(.vertical, 6)
                    .background(AG.Palette.successFill(scheme).opacity(0.45))
                }

                deviceLane(
                    kind: "输入",
                    symbol: "mic.fill",
                    accent: AG.Accent.input,
                    device: model.inputDevice
                )
            }
            .agCard(scheme)
        }
    }

    /// 右上角状态徽标
    private var statusBadge: some View {
        let aligned = !model.isMismatch
        return HStack(spacing: 4) {
            Circle()
                .fill(aligned ? Color.green : Color.orange)
                .frame(width: 5, height: 5)
            Text(aligned ? "已对齐" : "未对齐")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(aligned ? Color.green : Color.orange)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(Capsule().fill((aligned ? Color.green : Color.orange).opacity(0.12)))
    }

    /// 单条设备通道（输出 / 输入）
    /// 层级：设备名（15pt 半粗）> 通道标签（11pt 中性）> 能力徽标
    private func deviceLane(kind: String, symbol: String, accent: Color, device: AudioDeviceInfo?) -> some View {
        HStack(spacing: AG.Spacing.lg) {
            ZStack {
                RoundedRectangle(cornerRadius: AG.Radius.icon, style: .continuous)
                    .fill(accent.opacity(0.12))
                    .frame(width: 26, height: 26)
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(kind)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(accent)
                    .kerning(0.5)
                Text(device?.name ?? "无设备")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            Spacer(minLength: AG.Spacing.sm)

            if let device = device {
                Text(device.capabilityText)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(AG.Palette.secondary(scheme))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(AG.Palette.chip(scheme)))
            }
        }
        .padding(.horizontal, AG.Spacing.lg)
        .padding(.vertical, AG.Spacing.md + 1)
    }

    // MARK: 设备列表

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: AG.Spacing.md) {
            HStack(spacing: AG.Spacing.sm) {
                Text("切换设备")
                    .agSectionLabel(scheme)
                Spacer(minLength: AG.Spacing.sm)
                Text("点击即同时切换输入与输出")
                    .font(AG.Font.micro)
                    .foregroundStyle(AG.Palette.tertiary(scheme))
            }

            VStack(spacing: 0) {
                let list = model.sortedDevices
                ForEach(Array(list.enumerated()), id: \.element.uid) { index, device in
                    if index > 0 {
                        Divider().overlay(AG.Palette.hairline(scheme)).padding(.leading, 46)
                    }
                    DeviceRow(device: device,
                              isCurrent: model.isCurrent(device),
                              isOutputOnly: model.isCurrentOutput(device),
                              isInputOnly: model.isCurrentInput(device),
                              isPreferred: model.preferredUID == device.uid,
                              action: { model.selectDevice(device) },
                              onHide: { model.hideDevice(device) })
                }
            }
            .agCard(scheme)

            if !model.hiddenUIDs.isEmpty {
                Button {
                    model.unhideAll()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "eye.slash")
                            .font(.system(size: 10, weight: .medium))
                        Text("恢复已隐藏（\(model.hiddenUIDs.count)）")
                            .font(AG.Font.captionEmphasis)
                    }
                    .foregroundStyle(AG.Palette.secondary(scheme))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(AG.Palette.chip(scheme)))
                }
                .buttonStyle(.plain)
                .help("恢复所有被隐藏的设备")
            }
        }
    }

    // MARK: 智能规则

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: AG.Spacing.md) {
            Text("智能规则")
                .agSectionLabel(scheme)

            VStack(spacing: 0) {
                ruleToggle(title: "新设备接入仅提醒",
                           caption: "插拔耳机时只通知，不抢走当前设备",
                           isOn: Binding(get: { model.noAutoSwitch }, set: { model.setNoAutoSwitch($0) }))
                Divider().overlay(AG.Palette.hairline(scheme)).padding(.leading, AG.Spacing.lg)
                ruleToggle(title: "锁定输入输出为同一设备",
                           caption: "带麦克风的耳机作为输出时，输入也用它",
                           isOn: Binding(get: { model.lockSame }, set: { model.setLockSame($0) }))
                Divider().overlay(AG.Palette.hairline(scheme)).padding(.leading, AG.Spacing.lg)
                ruleToggle(title: "首选设备重连后自动恢复",
                           caption: preferredCaption,
                           isOn: Binding(get: { model.autoRestore }, set: { model.setAutoRestore($0) }))
            }
            .agCard(scheme)
        }
    }

    private var preferredCaption: String {
        if let uid = model.preferredUID, let name = model.deviceName(forUID: uid) {
            return "上次选择：\(name)"
        }
        return "在列表中点击一次设备即可记住"
    }

    private func ruleToggle(title: String, caption: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(AG.Font.bodyEmphasis)
                    .foregroundStyle(.primary)
                Text(caption)
                    .font(AG.Font.caption)
                    .foregroundStyle(AG.Palette.secondary(scheme))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 1)
        }
        .toggleStyle(AGSwitchStyle(scheme: scheme))
        .padding(.horizontal, AG.Spacing.lg)
        .padding(.vertical, AG.Spacing.md)
    }

    // MARK: 底部工具条

    private var toolbarSection: some View {
        VStack(spacing: 0) {
            // 与内容区之间的分隔线：向内收进，避免顶到面板圆角
            Divider()
                .overlay(AG.Palette.hairline(scheme))
                .padding(.horizontal, AG.Spacing.lg)

            // 主操作：三个并列动作
            HStack(spacing: AG.Spacing.md) {
                toolbarButton("重新对齐", systemImage: "arrow.triangle.2.circlepath", action: { model.reapplyNow() })
                toolbarButton("测试通知", systemImage: "bell.badge", action: { model.sendTestNotification() })
                toolbarButton("声音设置", systemImage: "slider.horizontal.3", action: { model.openSoundSettings() })
            }
            .padding(.horizontal, AG.Spacing.xl)
            .padding(.top, AG.Spacing.md)
            .padding(.bottom, AG.Spacing.md)

            // 次级操作：开关 + 文字链接
            HStack(spacing: AG.Spacing.md) {
                Toggle(isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) })) {
                    Text("登录时自动启动")
                        .font(AG.Font.caption)
                        .foregroundStyle(.primary)
                }
                .toggleStyle(AGSwitchStyle(scheme: scheme, compact: true))
                .fixedSize()

                Spacer(minLength: AG.Spacing.sm)

                footerLink("打赏", systemImage: "heart.fill", tint: .pink, action: { model.showDonate() })
                footerLink("关于", tint: AG.Palette.secondary(scheme), action: { model.showAbout() })
                footerLink("退出", tint: Color.red.opacity(0.85), action: { model.quit() })
            }
            .padding(.horizontal, AG.Spacing.xl)
            .padding(.top, AG.Spacing.md)
            .padding(.bottom, AG.Spacing.md + 2)
        }
        // 注意：这里不要铺任何矩形背景。
        // 矩形背景是直角矩形，会伸出面板的圆角之外，在深色模式下表现为
        // 底部左右两角出现可见的亮色直角方块。分层靠分隔线与留白表达即可。
    }

    /// 主操作按钮：图标 + 文字的胶囊按钮
    private func toolbarButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(AG.Palette.secondary(scheme))
                Text(title)
                    .font(AG.Font.bodyEmphasis)
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(AGPlainButtonStyle())
        .background(
            RoundedRectangle(cornerRadius: AG.Radius.control, style: .continuous)
                .fill(AG.Palette.card(scheme))
                .overlay(
                    RoundedRectangle(cornerRadius: AG.Radius.control, style: .continuous)
                        .strokeBorder(AG.Palette.cardStroke(scheme), lineWidth: 0.5)
                )
        )
    }

    /// 次级文字链接
    private func footerLink(_ title: String,
                            systemImage: String? = nil,
                            tint: Color,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 10, weight: .semibold))
                }
                Text(title)
                    .font(AG.Font.caption)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 设备行

struct DeviceRow: View {
    let device: AudioDeviceInfo
    let isCurrent: Bool
    /// 仅是当前默认输出（输入在别的设备）
    let isOutputOnly: Bool
    /// 仅是当前默认输入
    let isInputOnly: Bool
    let isPreferred: Bool
    let action: () -> Void
    let onHide: () -> Void

    @Environment(\.colorScheme) private var scheme
    @StateObject private var hover = HoverModel()

    var body: some View {
        ZStack(alignment: .trailing) {
            Button(action: action) {
                HStack(spacing: AG.Spacing.md) {
                    iconView

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: AG.Spacing.sm) {
                            Text(device.name)
                                .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                                .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            if isPreferred {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 8.5))
                                    .foregroundStyle(Color.orange.opacity(0.85))
                                    .help("首选设备")
                            }
                        }
                        HStack(spacing: AG.Spacing.sm) {
                            if isCurrent {
                                Text("使用中")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundStyle(Color.accentColor)
                            } else if isOutputOnly {
                                Text("输出中")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(Color.accentColor.opacity(0.85))
                            } else if isInputOnly {
                                Text("输入中")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(AG.Palette.secondary(scheme))
                            } else {
                                Text(device.capabilityText)
                                    .font(AG.Font.micro)
                                    .foregroundStyle(AG.Palette.tertiary(scheme))
                            }
                        }
                    }

                    Spacer(minLength: AG.Spacing.sm)

                    // 当前设备：填充式选中标记
                    if isCurrent {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .transition(.scale.combined(with: .opacity))
                    } else {
                        Color.clear.frame(width: 15, height: 15)
                    }
                }
                .padding(.horizontal, AG.Spacing.lg)
                .padding(.vertical, AG.Spacing.md)
                .contentShape(Rectangle())
                .background(
                    RoundedRectangle(cornerRadius: AG.Radius.chip, style: .continuous)
                        .fill(hover.hovering && !isCurrent ? AG.Palette.hover(scheme) : Color.clear)
                )
                .padding(.horizontal, AG.Spacing.sm)
                .padding(.vertical, 2)
            }
            .buttonStyle(.plain)

            // 悬停非当前设备时，右侧出现"隐藏"按钮
            if hover.hovering && !isCurrent {
                Button(action: onHide) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(AG.Palette.secondary(scheme))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(AG.Palette.chip(scheme)))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("从列表中隐藏此设备")
                .padding(.trailing, AG.Spacing.lg)
            }
        }
        .onHover { hover.hovering = $0 }
    }

    private var iconView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: AG.Radius.icon, style: .continuous)
                .fill(isCurrent ? AnyShapeStyle(Color.accentColor.gradient)
                               : AnyShapeStyle(isOutputOnly ? AnyShapeStyle(Color.accentColor.opacity(0.16))
                                                             : AnyShapeStyle(AG.Palette.iconNeutralFill(scheme))))
                .frame(width: 28, height: 28)
            Image(systemName: device.sfSymbol)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isCurrent ? Color.white : deviceAccent)
        }
    }

    /// 非当前设备的图标统一使用低饱和的中性色，保持整体克制；
    /// 强调色只留给「当前正在使用」的设备，形成清晰的视觉重心。
    private var deviceAccent: Color {
        if isCurrent || isOutputOnly { return Color.accentColor }
        return AG.Palette.iconNeutral(scheme)
    }
}

// MARK: - 自定义开关样式

/// 仿 macOS 系统开关，但尺寸与配色为面板定制，与毛玻璃材质更协调
struct AGSwitchStyle: ToggleStyle {
    var scheme: ColorScheme
    var compact: Bool = false

    private let w: CGFloat = 38
    private let h: CGFloat = 22

    func makeBody(configuration: Configuration) -> some View {
        HStack {
            configuration.label
            Spacer(minLength: AG.Spacing.lg)
            Button {
                configuration.isOn.toggle()
            } label: {
                ZStack(alignment: configuration.isOn ? .trailing : .leading) {
                    Capsule()
                        .fill(knobBackground(isOn: configuration.isOn))
                        .frame(width: w, height: h)
                        .overlay(
                            Capsule()
                                .strokeBorder(Color.black.opacity(configuration.isOn ? 0 : 0.06), lineWidth: 0.5)
                        )
                    Circle()
                        .fill(Color.white)
                        .frame(width: h - 4, height: h - 4)
                        .shadow(color: Color.black.opacity(0.22), radius: 2, x: 0, y: 1)
                        .padding(2)
                }
                .frame(width: w, height: h)
                .animation(.spring(response: 0.28, dampingFraction: 0.75), value: configuration.isOn)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("开关")
            .accessibilityValue(configuration.isOn ? "开" : "关")
        }
    }

    private func knobBackground(isOn: Bool) -> Color {
        if isOn { return Color.accentColor }
        return scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.12)
    }
}

// MARK: - 轻量按钮样式（去除系统默认高亮边框）

struct AGPlainButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.55 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

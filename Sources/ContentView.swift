import SwiftUI

// MARK: - 根视图

struct ContentView: View {
    @ObservedObject var model: AppDelegate

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            statusCard
            devicesSection
            rulesSection
            footerSection
        }
        .padding(14)
        .frame(width: 344)
    }

    // MARK: 当前设备卡片

    private var statusCard: some View {
        VStack(spacing: 0) {
            statusRow(label: "输出", symbol: "speaker.wave.2.fill", tint: .blue, device: model.outputDevice)
            Divider().padding(.leading, 43)
            statusRow(label: "输入", symbol: "mic.fill", tint: .green, device: model.inputDevice)
            if model.isMismatch {
                Divider()
                Button {
                    model.fixMismatch()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.orange)
                        Text("输入与输出不是同一设备")
                            .font(.system(size: 12, weight: .medium))
                        Spacer(minLength: 4)
                        Text("立即对齐")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(Color.orange.opacity(0.10))
            }
        }
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func statusRow(label: String, symbol: String, tint: Color, device: AudioDeviceInfo?) -> some View {
        HStack(spacing: 9) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                        .fill(tint.gradient)
                )
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(device?.name ?? "无")
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if let device = device {
                Text(device.capabilityText)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(Capsule().fill(Color.primary.opacity(0.06)))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    // MARK: 切换设备

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("切换设备")
            VStack(spacing: 0) {
                let list = model.sortedDevices
                ForEach(Array(list.enumerated()), id: \.element.uid) { index, device in
                    if index > 0 {
                        Divider().padding(.leading, 52)
                    }
                    DeviceRow(device: device,
                              isCurrent: model.isCurrent(device),
                              action: { model.selectDevice(device) },
                              onHide: { model.hideDevice(device) })
                }
            }
            .background(cardBackground)
            HStack(spacing: 8) {
                Text("点击设备即可同时切换输入与输出")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                Spacer(minLength: 4)
                if !model.hiddenUIDs.isEmpty {
                    Button("恢复已隐藏（\(model.hiddenUIDs.count)）") {
                        model.unhideAll()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                }
            }
            .padding(.horizontal, 4)
        }
    }

    // MARK: 智能规则

    private var rulesSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            sectionTitle("智能规则")
            VStack(spacing: 0) {
                ruleToggle(title: "新设备接入仅提醒，不自动切换",
                           caption: "插拔耳机时只通知，不抢走当前设备",
                           isOn: Binding(get: { model.noAutoSwitch }, set: { model.setNoAutoSwitch($0) }))
                Divider().padding(.leading, 10)
                ruleToggle(title: "锁定输入输出为同一设备",
                           caption: "带麦克风的耳机作为输出时，输入也用它",
                           isOn: Binding(get: { model.lockSame }, set: { model.setLockSame($0) }))
                Divider().padding(.leading, 10)
                ruleToggle(title: "首选设备重连后自动恢复",
                           caption: preferredCaption,
                           isOn: Binding(get: { model.autoRestore }, set: { model.setAutoRestore($0) }))
            }
            .background(cardBackground)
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
                    .font(.system(size: 13))
                Text(caption)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .toggleStyle(.switch)
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
    }

    // MARK: 底部操作区

    private var footerSection: some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                footerButton("重新对齐", systemImage: "arrow.triangle.2.circlepath") { model.reapplyNow() }
                footerButton("测试通知", systemImage: "bell.badge") { model.sendTestNotification() }
                footerButton("声音设置", systemImage: "gearshape") { model.openSoundSettings() }
            }
            Divider().opacity(0.7)
            HStack(spacing: 10) {
                Toggle(isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) })) {
                    Text("登录时自动启动")
                        .font(.system(size: 12))
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                Spacer(minLength: 4)
                Button {
                    model.showDonate()
                } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("打赏")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundStyle(Color.pink)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("请作者喝杯咖啡")
                Button("关于") { model.showAbout() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(Color.accentColor)
                Button("退出") { model.quit() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.red)
            }
        }
    }

    private func footerButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }

    // MARK: 通用样式

    private func sectionTitle(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 4)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.primary.opacity(0.045))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
            )
    }
}

// MARK: - 设备行

/// 用 ObservableObject 承载悬停状态（本机只有命令行工具链，没有 SwiftUI 宏插件，不能用 @State）
final class HoverModel: ObservableObject {
    @Published var hovering = false
}

struct DeviceRow: View {
    let device: AudioDeviceInfo
    let isCurrent: Bool
    let action: () -> Void
    let onHide: () -> Void

    @StateObject private var hover = HoverModel()

    var body: some View {
        ZStack(alignment: .trailing) {
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: device.sfSymbol)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(isCurrent ? Color.white : Color.accentColor)
                        .frame(width: 28, height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                                .fill(isCurrent
                                      ? AnyShapeStyle(Color.accentColor.gradient)
                                      : AnyShapeStyle(Color.accentColor.opacity(0.12)))
                        )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(device.name)
                            .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text(device.capabilityText)
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    if isCurrent {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                    } else {
                        // 占位：保证悬停出现隐藏按钮时文字宽度不跳动
                        Color.clear.frame(width: 15, height: 15)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .contentShape(Rectangle())
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(hover.hovering && !isCurrent ? Color.primary.opacity(0.055) : Color.clear)
                )
                .padding(.horizontal, 4)
                .padding(.vertical, 1.5)
            }
            .buttonStyle(.plain)

            // 悬停非当前设备时，右侧出现"隐藏"按钮（用于系统报告有音频能力、但实际空置无声的设备）
            if hover.hovering && !isCurrent {
                Button(action: onHide) {
                    Image(systemName: "eye.slash")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("从列表中隐藏此设备")
                .padding(.trailing, 10.5)
            }
        }
        .onHover { hover.hovering = $0 }
    }
}

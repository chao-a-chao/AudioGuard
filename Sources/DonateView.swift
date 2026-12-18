import AppKit
import SwiftUI

// MARK: - 收款码图片加载

enum DonateQR {
    /// 打包后从 App Bundle 的 Resources 读取；开发预览（直接编译源码）时回退到仓库里的 Resources 目录
    static let image: NSImage? = {
        if let url = Bundle.main.url(forResource: "donate_qr", withExtension: "jpg"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        let devURL = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/donate_qr.jpg")
        return NSImage(contentsOf: devURL)
    }()
}

// MARK: - 打赏窗口

struct DonateView: View {
    var onClose: (() -> Void)?

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "heart.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.pink)
                    Text("请作者喝杯咖啡")
                        .font(.system(size: 17, weight: .semibold))
                }
                Text("音频守卫完全免费，如果它帮到了你，\n欢迎微信扫码打赏，支持持续维护与更新。")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(2)
            }

            qrCard

            Text("微信扫码 · 感谢每一份支持")
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)

            Button("关闭") { onClose?() }
                .keyboardShortcut(.cancelAction)
                .controlSize(.regular)
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 18)
        .frame(width: 320)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var qrCard: some View {
        if let image = DonateQR.image {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: 236)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                )
                .shadow(color: .black.opacity(0.14), radius: 10, x: 0, y: 4)
                .accessibilityLabel("微信打赏收款二维码")
        } else {
            VStack(spacing: 8) {
                Image(systemName: "qrcode")
                    .font(.system(size: 40, weight: .regular))
                    .foregroundStyle(.secondary)
                Text("未找到收款码图片")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
            .frame(width: 236, height: 300)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.primary.opacity(0.05))
            )
        }
    }
}

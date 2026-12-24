import AppKit
import SwiftUI
import CoreAudio

// 预览脚本：用与 AppDelegate.makePanelIfNeeded() 一致的「圆角容器 + masksToBounds」结构离屏渲染，
// 保证预览图的圆角表现与运行时一致。
//
// 两个关键点：
// 1. 圆角由 AppKit 的 container.layer?.cornerRadius + masksToBounds 负责，
//    而不是 SwiftUI 的 clipShape（后者在 background/shadow 组合下会在右下角残留直角块）。
// 2. 不用 NSVisualEffectView：它在离屏渲染时会跟随宿主窗口的系统外观，
//    无法可靠控制深浅色。这里用等效的纯色材质代替。

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)

let model = AppDelegate()
let usb = kAudioDeviceTransportTypeUSB
let bt = kAudioDeviceTransportTypeBluetooth
let builtin = kAudioDeviceTransportTypeBuiltIn
let hdmi = kAudioDeviceTransportTypeHDMI
let virt = kAudioDeviceTransportTypeVirtual

let devices: [AudioDeviceInfo] = [
    AudioDeviceInfo(uid: "u1", name: "HECATE G2 GAMING HEADSET", outputID: 110, inputID: 110, transport: usb),
    AudioDeviceInfo(uid: "u2", name: "Realtek USB2.0 Audio", outputID: 104, inputID: 99, transport: usb),
    AudioDeviceInfo(uid: "u3", name: "REDMI Buds 8 Pro", outputID: 120, inputID: 120, transport: bt),
    AudioDeviceInfo(uid: "u4", name: "Mac mini扬声器", outputID: 93, inputID: nil, transport: builtin),
    AudioDeviceInfo(uid: "u5", name: "PHL275E9", outputID: 136, inputID: nil, transport: hdmi),
    AudioDeviceInfo(uid: "u6", name: "OrayVirtualAudioDevice", outputID: 72, inputID: 72, transport: virt)
]

/// 渲染一张成品图：桌面渐变背景 + 圆角面板
@MainActor func render(name: String, scheme: ColorScheme, mismatch: Bool) {
    if mismatch {
        model.debugSetState(devices: devices, output: 104, input: 110, preferred: "u2", autoRestore: true)
    } else {
        model.debugSetState(devices: devices, output: 104, input: 99, preferred: "u2", autoRestore: false)
    }

    let panelWidth = AG.panelWidth
    let margin: CGFloat = 40

    // ---- 桌面背景 ----
    let backdrop = NSView(frame: NSRect(x: 0, y: 0, width: panelWidth + margin * 2, height: 1000))
    backdrop.wantsLayer = true
    let colors: [NSColor] = scheme == .dark
        ? [NSColor(calibratedWhite: 0.26, alpha: 1),
           NSColor(calibratedWhite: 0.13, alpha: 1),
           NSColor(calibratedWhite: 0.32, alpha: 1)]
        : [NSColor(calibratedRed: 0.72, green: 0.78, blue: 0.88, alpha: 1),
           NSColor(calibratedRed: 0.88, green: 0.85, blue: 0.80, alpha: 1),
           NSColor(calibratedRed: 0.66, green: 0.74, blue: 0.82, alpha: 1)]
    let gradient = NSGradient(colors: colors)!
    gradient.draw(in: backdrop.bounds, angle: -60)

    // ---- 面板内容 ----
    let host = NSHostingView(rootView: ContentView(model: model, scrollable: false)
        .frame(width: panelWidth)
        .environment(\.colorScheme, scheme))
    host.frame = NSRect(x: 0, y: 0, width: panelWidth, height: 900)
    host.layoutSubtreeIfNeeded()
    let height = ceil(host.fittingSize.height)

    // ---- 圆角容器（与运行时一致）----
    let container = NSView(frame: NSRect(x: margin, y: margin, width: panelWidth, height: height))
    container.wantsLayer = true
    container.layer?.backgroundColor = NSColor.clear.cgColor
    container.layer?.cornerRadius = 14
    container.layer?.cornerCurve = .continuous
    container.layer?.masksToBounds = true
    container.layer?.shadowColor = NSColor.black.cgColor
    container.layer?.shadowOpacity = scheme == .dark ? 0.5 : 0.24
    container.layer?.shadowRadius = 20
    container.layer?.shadowOffset = NSSize(width: 0, height: -10)

    // 材质层：用纯色代替 NSVisualEffectView（离屏渲染拿不到桌面背景做 behindWindow 混合）
    let material = NSView(frame: container.bounds)
    material.wantsLayer = true
    material.layer?.backgroundColor = (scheme == .dark
        ? NSColor(calibratedWhite: 0.17, alpha: 0.97)
        : NSColor(calibratedWhite: 0.99, alpha: 0.93)).cgColor
    material.autoresizingMask = [.width, .height]
    material.addSubview(host)
    container.addSubview(material)

    host.frame = NSRect(x: 0, y: 0, width: panelWidth, height: height)
    material.frame = NSRect(x: 0, y: 0, width: panelWidth, height: height)
    backdrop.addSubview(container)
    backdrop.frame = NSRect(x: 0, y: 0, width: panelWidth + margin * 2, height: height + margin * 2)
    backdrop.layoutSubtreeIfNeeded()

    guard let rep = backdrop.bitmapImageRepForCachingDisplay(in: backdrop.bounds) else {
        print("render failed", name)
        return
    }
    backdrop.cacheDisplay(in: backdrop.bounds, to: rep)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        print("render failed", name)
        return
    }
    let path = "/tmp/ag_final_\(name).png"
    try! png.write(to: URL(fileURLWithPath: path))
    print("saved", path, rep.pixelsWide, rep.pixelsHigh)
}

MainActor.assumeIsolated {
    render(name: "light", scheme: .light, mismatch: false)
    render(name: "dark", scheme: .dark, mismatch: false)
    render(name: "mismatch", scheme: .light, mismatch: true)
}

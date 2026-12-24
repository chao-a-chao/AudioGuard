import AppKit
import Combine
import CoreAudio
import ServiceManagement
import SwiftUI

/// 无边框、不抢焦点的浮动面板（像控制中心那样，点开时不激活本应用，因此不会有激活卡顿）
final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// 能感知 SwiftUI 内容高度变化的 HostingView（输入输出不一致警告条出现/消失时高度会变）
final class AutoSizingHostingView<Content: View>: NSHostingView<Content> {
    var onSizeMayChange: (() -> Void)?

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        DispatchQueue.main.async { [weak self] in
            self?.onSizeMayChange?()
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, ObservableObject {
    private let center = AudioCenter()
    private let defaults = UserDefaults.standard
    private var statusItem: NSStatusItem!

    // 自绘面板
    private let panelWidth: CGFloat = AG.panelWidth
    private var panel: FloatingPanel?
    private var hostingView: AutoSizingHostingView<ContentView>?
    private var panelIsOpen = false
    private var donateWindow: NSWindow?
    private var globalClickMonitor: Any?
    private var localClickMonitor: Any?
    private var escMonitor: Any?
    private var workspaceObserver: NSObjectProtocol?

    // 运行时状态（@Published 驱动 SwiftUI 面板实时刷新）
    @Published private(set) var devices: [AudioDeviceInfo] = []
    @Published private(set) var outputID: AudioDeviceID = 0
    @Published private(set) var inputID: AudioDeviceID = 0
    @Published private(set) var inputOnlyOverride = false
    @Published private(set) var launchAtLogin = false

    // 设置项
    @Published private(set) var noAutoSwitch = true
    @Published private(set) var lockSame = true
    @Published private(set) var autoRestore = false
    @Published private(set) var preferredUID: String?
    /// 用户手动从列表中隐藏的设备（系统报告有音频能力、但实际空置/无声的设备）
    @Published private(set) var hiddenUIDs: Set<String> = []

    private var knownUIDs: Set<String> = []
    private var lastOutputID: AudioDeviceID = 0
    private var lastInputID: AudioDeviceID = 0
    private var suppressUntil: Date = .distantPast
    private var initialized = false
    private var recentArrivals: [String: Date] = [:]
    private var pendingRefresh: DispatchWorkItem?
    private var updateTimer: Timer?
    private var manualCheckInProgress = false
    private var failedUpdateNotifiedVersions: Set<String> = []
    private var isShowingAlert = false

    private var debugEnabled: Bool {
        ProcessInfo.processInfo.environment["AUDIOGUARD_DEBUG"] != nil
            || FileManager.default.fileExists(atPath: "/tmp/audioguard_debug_on")
    }

    private func debugLog(_ message: String) {
        guard debugEnabled else { return }
        let url = URL(fileURLWithPath: "/tmp/audioguard_debug.log")
        let line = message + "\n"
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile()
            h.write(line.data(using: .utf8)!)
            try? h.close()
        } else {
            try? line.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    private let keyNoAutoSwitch = "noAutoSwitch"
    private let keyLockSame = "lockSame"
    private let keyAutoRestore = "autoRestore"
    private let keyPreferredUID = "preferredUID"
    private let keyHiddenUIDs = "hiddenUIDs"

    // MARK: - 生命周期

    func applicationDidFinishLaunching(_ notification: Notification) {
        defaults.register(defaults: [
            keyNoAutoSwitch: true,
            keyLockSame: true,
            keyAutoRestore: false
        ])
        noAutoSwitch = defaults.bool(forKey: keyNoAutoSwitch)
        lockSame = defaults.bool(forKey: keyLockSame)
        autoRestore = defaults.bool(forKey: keyAutoRestore)
        preferredUID = defaults.string(forKey: keyPreferredUID)
        hiddenUIDs = Set(defaults.stringArray(forKey: keyHiddenUIDs) ?? [])
        launchAtLogin = currentLaunchAtLogin()

        Notifier.shared.setup()

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(statusItemClicked)
            button.sendAction(on: [.leftMouseUp])
        }
        updateStatusIcon()

        center.startListening { [weak self] in
            self?.scheduleRefresh()
        }

        refresh()

        // 启动时就把面板和 SwiftUI 视图建好并预热，首次点击不再有创建/首帧卡顿
        makePanelIfNeeded()
        prewarmPanel()

        observeOtherAppActivation()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self = self else { return }
            let outName = self.device(self.outputID)?.name ?? "未知"
            let inName = self.device(self.inputID)?.name ?? "未知"
            Notifier.shared.send(title: "音频守卫已启动",
                                 body: "当前输出：\(outName)；当前输入：\(inName)。新设备接入时只提醒、不自动切换。")
        }

        // 调试用：把状态栏图标位置写入日志
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let w = self?.statusItem.button?.window else { return }
            self?.debugLog("statusItem window frame=\(w.frame) screen=\(w.screen?.frame ?? .zero)")
        }

        // 自动检查更新：启动后静默检查一次，之后每 6 小时检查一次，有新版本自动安装并重启
        scheduleAutomaticUpdateChecks()

        // 调试用：设置 AUDIOGUARD_OPEN_DONATE=1 启动时直接展开打赏窗口（便于截图/验证）
        if ProcessInfo.processInfo.environment["AUDIOGUARD_OPEN_DONATE"] != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
                self?.showDonate()
            }
        }

        // 用户手动启动（非登录自启）时自动展开面板，给一个"应用已打开"的明确反馈
        if !launchedAsLoginItem {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self = self, !self.panelIsOpen else { return }
                if self.donateWindow != nil { return }
                self.showPanel()
            }
        }
    }

    /// 是否由"登录时自动启动"拉起（这种情况不自动弹出面板，避免每次登录都弹）
    private var launchedAsLoginItem: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        guard event.eventID == AEEventID(0x6F617070) else { return false }          // 'oapp'
        guard let desc = event.paramDescriptor(forKeyword: AEKeyword(0x70726474)) else { return false } // 'prdt'
        return desc.enumCodeValue == 0x6C676974                                    // 'lgit'
    }

    /// 用户从启动台 / 应用程序 / Finder 再次打开时，展开面板（本应用不占 Dock，只在菜单栏显示）
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !panelIsOpen && !isShowingAlert && donateWindow == nil {
            showPanel()
        }
        return false
    }

    // MARK: - 自动更新

    private func scheduleAutomaticUpdateChecks() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 4.0) { [weak self] in
            self?.autoCheckForUpdates()
        }
        let timer = Timer(timeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            self?.autoCheckForUpdates()
        }
        RunLoop.main.add(timer, forMode: .common)
        updateTimer = timer
    }

    private func autoCheckForUpdates() {
        let checker = UpdateChecker.shared
        guard !checker.isUpdating else { return }
        checker.check { [weak self] outcome in
            guard let self = self else { return }
            switch outcome {
            case .available(let release):
                self.debugLog("auto update available: \(release.version)")
                self.installUpdate(release, manual: false)
            case .upToDate(let latest):
                self.debugLog("auto update check: up to date (\(latest))")
            case .failure(let message):
                self.debugLog("auto update check failed: \(message)")
            }
        }
    }

    private func installUpdate(_ release: UpdateRelease, manual: Bool) {
        let checker = UpdateChecker.shared
        guard !checker.isUpdating else { return }
        closePanel()
        Notifier.shared.send(title: "发现新版本 v\(release.version)",
                             body: "音频守卫正在下载并自动更新，完成后会自动重启。")
        checker.downloadAndInstall(release) { [weak self] result in
            guard let self = self else { return }
            switch result {
            case .success:
                self.debugLog("update \(release.version) installed, restarting")
                Notifier.shared.send(title: "音频守卫更新完成",
                                     body: "已更新到 v\(release.version)，正在重新启动。")
                DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                    NSApp.terminate(nil)
                }
            case .failure(let error):
                self.debugLog("update \(release.version) install failed: \(error.localizedDescription)")
                if manual {
                    self.presentAlert(title: "更新失败",
                                      text: "\(error.localizedDescription)\n\n将打开发布页面，请手动下载新版本 v\(release.version)。")
                    NSWorkspace.shared.open(release.pageURL)
                } else if !self.failedUpdateNotifiedVersions.contains(release.version) {
                    self.failedUpdateNotifiedVersions.insert(release.version)
                    Notifier.shared.send(title: "自动更新未完成",
                                         body: "v\(release.version) 更新失败：\(error.localizedDescription)。可在「关于 → 检查更新」中重试。")
                }
            }
        }
    }

    /// 关于窗口里的「检查更新」（手动触发）
    func checkForUpdates() {
        closePanel()
        let checker = UpdateChecker.shared
        if checker.isUpdating {
            presentAlert(title: "正在更新", text: "新版本正在下载安装，完成后应用会自动重启。")
            return
        }
        if manualCheckInProgress { return }
        manualCheckInProgress = true
        checker.check(force: true) { [weak self] outcome in
            guard let self = self else { return }
            self.manualCheckInProgress = false
            let current = checker.currentVersion
            switch outcome {
            case .upToDate(let latest):
                self.presentAlert(title: "已是最新版本",
                                  text: "当前版本 \(current)，GitHub 上最新版本为 \(latest)。\n\n有新版本发布时，音频守卫会在后台自动更新。")
            case .available(let release):
                let notes = release.notes.trimmingCharacters(in: .whitespacesAndNewlines)
                let preview = notes.isEmpty ? "" : "\n\n更新说明：\n" + String(notes.prefix(600))
                let alert = NSAlert()
                alert.messageText = "发现新版本 v\(release.version)"
                alert.informativeText = "当前版本 \(current)，最新版本 \(release.version)。\(preview)\n\n是否立即下载并安装？安装完成后应用会自动重启。"
                alert.addButton(withTitle: "立即更新")
                alert.addButton(withTitle: "稍后")
                if self.runAlert(alert) == .alertFirstButtonReturn {
                    self.installUpdate(release, manual: true)
                }
            case .failure(let message):
                let alert = NSAlert()
                alert.messageText = "检查更新失败"
                alert.informativeText = "\(message)\n\n请检查网络连接，或前往 GitHub Releases 页面手动下载。"
                alert.addButton(withTitle: "打开发布页")
                alert.addButton(withTitle: "好")
                if self.runAlert(alert) == .alertFirstButtonReturn {
                    NSWorkspace.shared.open(checker.releasesPageURL)
                }
            }
        }
    }

    private func presentAlert(title: String, text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: "好")
        _ = runAlert(alert)
    }

    /// 弹出模态提示框（菜单栏应用需要先激活自己，弹窗期间不自动展开面板）
    private func runAlert(_ alert: NSAlert) -> NSApplication.ModalResponse {
        isShowingAlert = true
        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()
        isShowingAlert = false
        return response
    }

    // MARK: - 面板：创建 / 预热 / 尺寸同步

    private func makePanelIfNeeded() {
        guard panel == nil else { return }

        let host = AutoSizingHostingView(rootView: ContentView(model: self))
        host.translatesAutoresizingMaskIntoConstraints = true
        host.autoresizingMask = [.width, .height]
        host.frame = NSRect(x: 0, y: 0, width: panelWidth, height: 600)

        // 用一层普通圆角裁剪容器包住毛玻璃视图：直接把 cornerRadius 设在 NSVisualEffectView 上时，
        // 系统材质会在窗口四角（圆角之外）渗出一个小方块，底部圆角看起来就像被切成了直角
        let container = NSView(frame: NSRect(x: 0, y: 0, width: panelWidth, height: 600))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor
        container.layer?.cornerRadius = 14
        container.layer?.cornerCurve = .continuous
        container.layer?.masksToBounds = true

        let effect = NSVisualEffectView(frame: container.bounds)
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.autoresizingMask = [.width, .height]
        effect.addSubview(host)
        container.addSubview(effect)

        let p = FloatingPanel(contentRect: NSRect(x: 0, y: 0, width: panelWidth, height: 600),
                              styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered,
                              defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = true
        p.level = .popUpMenu
        p.hidesOnDeactivate = false
        p.isMovable = false
        p.isReleasedWhenClosed = false
        p.animationBehavior = .none
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        p.contentView = container

        panel = p
        hostingView = host

        host.onSizeMayChange = { [weak self] in
            self?.syncPanelSize()
        }
        syncPanelSize()
    }

    /// 屏幕外短暂渲染一次，让 SwiftUI 首帧、毛玻璃材质提前就绪
    private func prewarmPanel() {
        guard let panel = panel else { return }
        panel.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        panel.orderFrontRegardless()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self = self else { return }
            if !self.panelIsOpen {
                self.panel?.orderOut(nil)
            }
        }
    }

    /// 内容高度变化时（例如警告条出现/消失）：保持面板顶部不动，只伸缩高度，绝不移动位置
    private func syncPanelSize() {
        guard let panel = panel, let host = hostingView else { return }
        let fit = host.fittingSize
        guard fit.height > 10 else { return }
        let newHeight = ceil(fit.height)
        let newSize = NSSize(width: panelWidth, height: newHeight)
        guard abs(panel.frame.height - newHeight) >= 0.5 else { return }

        if panelIsOpen {
            var f = panel.frame
            let top = f.maxY
            f.size = newSize
            f.origin.y = top - newHeight
            panel.setFrame(f, display: true)
            panel.invalidateShadow()
        } else {
            var f = panel.frame
            f.size = newSize
            panel.setFrame(f, display: false)
        }
        host.frame = NSRect(origin: .zero, size: newSize)
    }

    // MARK: - 面板：显示 / 隐藏

    @objc private func statusItemClicked() {
        if panelIsOpen {
            closePanel()
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        makePanelIfNeeded()
        guard let panel = panel, let host = hostingView,
              let button = statusItem.button, let buttonWindow = button.window else { return }

        host.layoutSubtreeIfNeeded()
        let fit = host.fittingSize
        let height = max(ceil(fit.height), 120)
        let size = NSSize(width: panelWidth, height: height)

        let buttonFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        let screen = buttonWindow.screen ?? NSScreen.main
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = buttonFrame.midX - panelWidth / 2
        x = max(vf.minX + 8, min(x, vf.maxX - panelWidth - 8))
        var top = buttonFrame.minY - 6
        if top > vf.maxY - 2 { top = vf.maxY - 2 }
        var y = top - height
        if y < vf.minY + 8 { y = vf.minY + 8 }

        panel.setFrame(NSRect(x: x, y: y, width: panelWidth, height: height), display: true)
        host.frame = NSRect(origin: .zero, size: size)
        panel.invalidateShadow()
        panel.orderFrontRegardless()
        panel.makeKey()
        panelIsOpen = true
        installEventMonitors()
        debugLog("showPanel frame=\(panel.frame) fit=\(fit) button=\(buttonFrame)")
    }

    private func closePanel() {
        panelIsOpen = false
        panel?.orderOut(nil)
        removeEventMonitors()
    }

    private func installEventMonitors() {
        if globalClickMonitor == nil {
            globalClickMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                self?.closePanel()
            }
        }
        if localClickMonitor == nil {
            localClickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self = self, let panel = self.panel, panel.isVisible else { return event }
                if event.window === panel { return event }
                if event.window === self.statusItem.button?.window { return event }
                self.closePanel()
                return event
            }
        }
        if escMonitor == nil {
            escMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.keyCode == 53, self?.panelIsOpen == true {
                    self?.closePanel()
                    return nil
                }
                return event
            }
        }
    }

    private func removeEventMonitors() {
        if let m = globalClickMonitor {
            NSEvent.removeMonitor(m)
            globalClickMonitor = nil
        }
        if let m = localClickMonitor {
            NSEvent.removeMonitor(m)
            localClickMonitor = nil
        }
        if let m = escMonitor {
            NSEvent.removeMonitor(m)
            escMonitor = nil
        }
    }

    /// 用户切到别的 App 时收起面板（本应用从不激活，所以靠这个通知感知）
    private func observeOtherAppActivation() {
        workspaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self = self else { return }
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            let isSelf = app.processIdentifier == ProcessInfo.processInfo.processIdentifier
            self.debugLog("didActivateApplication \(app.localizedName ?? "?") self=\(isSelf) panelOpen=\(self.panelIsOpen)")
            if isSelf {
                // 从启动台 / 应用程序 / Finder 再次打开本应用时，展开面板（弹窗 / 打赏窗口期间不弹）
                if !self.panelIsOpen && !self.isShowingAlert && self.donateWindow == nil {
                    self.showPanel()
                }
                return
            }
            if self.panelIsOpen {
                self.closePanel()
            }
        }
    }

    // MARK: - 事件刷新（带防抖）

    private func scheduleRefresh() {
        pendingRefresh?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        pendingRefresh = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }

    private func refresh() {
        let previousDevices = devices
        let snapshot = center.snapshot()
        devices = snapshot.devices
        outputID = snapshot.output
        inputID = snapshot.input

        let currentUIDs = Set(devices.map { $0.uid })
        let newDevices = initialized ? devices.filter { !knownUIDs.contains($0.uid) } : []
        let removedDevices = initialized ? previousDevices.filter { !currentUIDs.contains($0.uid) } : []
        knownUIDs = currentUIDs

        if !initialized {
            initialized = true
            lastOutputID = outputID
            lastInputID = inputID
            rebuildAndUpdate()
            return
        }

        // 自己刚改过默认设备，等待系统事件回声，不做纠偏
        if Date() < suppressUntil {
            lastOutputID = outputID
            lastInputID = inputID
            rebuildAndUpdate()
            return
        }

        // 1) 设备断开提醒（蓝牙被手机抢走、线被拔掉等）
        if !removedDevices.isEmpty {
            let names = removedDevices.map { "\($0.icon) \($0.name)" }.joined(separator: "、")
            let outName = device(outputID)?.name ?? "未知"
            let inName = device(inputID)?.name ?? "未知"
            Notifier.shared.send(title: "音频设备已断开",
                                 body: "\(names) 已断开，系统当前输出：\(outName)，输入：\(inName)。")
        }

        // 2) 新设备接入：只提醒，不自动切换
        if !newDevices.isEmpty {
            let names = newDevices.map { "\($0.icon) \($0.name)（\($0.capabilityText)）" }.joined(separator: "、")
            let outName = device(outputID)?.name ?? "未知"
            Notifier.shared.send(title: "检测到新设备接入",
                                 body: "\(names) 已接入，未自动切换。当前输出：\(outName)。点击菜单栏图标可一键同时切换输入和输出。")
        }

        // 记录新到设备的时间戳：系统有时会在设备出现后零点几秒才"延迟自动切换"，
        // 用这个时间窗口识别"切到了刚接入的设备"，把它还原回去。
        let now = Date()
        for d in newDevices { recentArrivals[d.uid] = now }
        recentArrivals = recentArrivals.filter { now.timeIntervalSince($0.value) < 8 }

        if !newDevices.isEmpty || !recentArrivals.isEmpty {
            if noAutoSwitch {
                // 首选设备重连后自动恢复（可选功能，默认关闭）
                if autoRestore,
                   let uid = preferredUID,
                   let preferred = devices.first(where: { $0.uid == uid }),
                   newDevices.contains(where: { $0.uid == uid }) {
                    applySwitch(to: preferred, savePreferred: false)
                    return
                }

                let recentUIDs = Set(recentArrivals.filter { now.timeIntervalSince($0.value) <= 5.0 }.keys)
                var reverted = false
                // 输出被切到了刚接入的设备 → 还原回原来的输出
                if let outDev = device(outputID), recentUIDs.contains(outDev.uid),
                   lastOutputID != 0, lastOutputID != outputID,
                   devices.contains(where: { $0.outputID == lastOutputID }) {
                    center.setDefault(lastOutputID, input: false)
                    outputID = lastOutputID
                    reverted = true
                }
                // 输入被切到了刚接入的设备 → 还原回原来的输入
                if let inDev = device(inputID), recentUIDs.contains(inDev.uid),
                   lastInputID != 0, lastInputID != inputID,
                   devices.contains(where: { $0.inputID == lastInputID }) {
                    center.setDefault(lastInputID, input: true)
                    inputID = lastInputID
                    reverted = true
                }
                if reverted {
                    suppressUntil = Date().addingTimeInterval(0.6)
                    lastOutputID = outputID
                    lastInputID = inputID
                    rebuildAndUpdate()
                    // 抑制窗口结束后再跑一次，完成"输入输出同设备"对齐
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
                        self?.scheduleRefresh()
                    }
                    return
                }
            }
        }

        // 3) 外部（系统 / 企业微信 / 其他 App）改动了输出设备 → 重置"仅输入"豁免
        if outputID != lastOutputID {
            inputOnlyOverride = false
        }

        // 4) 锁定输入输出为同一设备
        let corrected = enforceLockIfNeeded()

        lastOutputID = outputID
        lastInputID = inputID
        rebuildAndUpdate()

        if corrected {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.75) { [weak self] in
                self?.scheduleRefresh()
            }
        }
    }

    // MARK: - 核心规则

    /// 输出设备本身带麦克风时，强制输入也使用同一个设备。
    @discardableResult
    private func enforceLockIfNeeded() -> Bool {
        guard lockSame else { return false }
        guard let outDev = device(outputID), outDev.hasInput, let targetInput = outDev.inputID else { return false }
        guard inputID != targetInput else { return false }
        if inputOnlyOverride, let inDev = device(inputID), !inDev.hasOutput { return false }

        center.setDefault(targetInput, input: true)
        inputID = targetInput
        suppressUntil = Date().addingTimeInterval(0.6)
        lastOutputID = outputID
        lastInputID = inputID
        return true
    }

    /// 一键切换：能输入输出的设备，输入和输出同时切过去。
    private func applySwitch(to d: AudioDeviceInfo, savePreferred: Bool) {
        suppressUntil = Date().addingTimeInterval(0.7)
        inputOnlyOverride = false
        recentArrivals.removeValue(forKey: d.uid)

        if let outID = d.outputID {
            center.setDefault(outID, input: false)
            outputID = outID
        }

        if let inID = d.inputID {
            center.setDefault(inID, input: true)
            inputID = inID
            if !d.hasOutput {
                // 用户明确选了仅输入设备（例如独立麦克风），锁定逻辑尊重该选择
                inputOnlyOverride = true
            }
        }
        // 仅输出设备（显示器 / 内置扬声器）：只切输出，麦克风保持不动，
        // 避免把正在通话的麦克风莫名换走。

        if savePreferred && d.hasOutput {
            preferredUID = d.uid
            defaults.set(d.uid, forKey: keyPreferredUID)
        }

        lastOutputID = outputID
        lastInputID = inputID
        rebuildAndUpdate()

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.scheduleRefresh()
        }
    }

    // MARK: - 供界面调用的动作

    func selectDevice(_ d: AudioDeviceInfo) {
        applySwitch(to: d, savePreferred: true)
    }

    func fixMismatch() {
        guard let outDev = device(outputID), outDev.hasInput, let targetInput = outDev.inputID else { return }
        inputOnlyOverride = false
        center.setDefault(targetInput, input: true)
        inputID = targetInput
        suppressUntil = Date().addingTimeInterval(0.7)
        lastOutputID = outputID
        lastInputID = inputID
        rebuildAndUpdate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            self?.scheduleRefresh()
        }
    }

    func setNoAutoSwitch(_ value: Bool) {
        noAutoSwitch = value
        defaults.set(value, forKey: keyNoAutoSwitch)
        if !value { recentArrivals.removeAll() }
    }

    func setLockSame(_ value: Bool) {
        lockSame = value
        defaults.set(value, forKey: keyLockSame)
        if value {
            inputOnlyOverride = false
            _ = enforceLockIfNeeded()
        }
        rebuildAndUpdate()
    }

    func setAutoRestore(_ value: Bool) {
        autoRestore = value
        defaults.set(value, forKey: keyAutoRestore)
        if value,
           let uid = preferredUID,
           let preferred = devices.first(where: { $0.uid == uid }),
           preferred.outputID != outputID {
            applySwitch(to: preferred, savePreferred: false)
            return
        }
        rebuildAndUpdate()
    }

    func reapplyNow() {
        inputOnlyOverride = false
        _ = enforceLockIfNeeded()
        rebuildAndUpdate()
    }

    /// 把设备从列表中隐藏（仅影响显示，不影响系统音频行为）
    func hideDevice(_ d: AudioDeviceInfo) {
        hiddenUIDs.insert(d.uid)
        defaults.set(Array(hiddenUIDs), forKey: keyHiddenUIDs)
    }

    func unhideAll() {
        hiddenUIDs.removeAll()
        defaults.set([String](), forKey: keyHiddenUIDs)
    }

    func sendTestNotification() {
        let outName = device(outputID)?.name ?? "未知"
        Notifier.shared.send(title: "音频守卫 · 测试通知",
                             body: "通知工作正常。当前输出：\(outName)。")
    }

    func openSoundSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    func setLaunchAtLogin(_ value: Bool) {
        if #available(macOS 13.0, *) {
            let service = SMAppService.mainApp
            do {
                if value {
                    if service.status != .enabled { try service.register() }
                } else {
                    if service.status == .enabled { try service.unregister() }
                }
            } catch {
                let alert = NSAlert()
                alert.messageText = "无法设置登录时自动启动"
                alert.informativeText = "请先把「音频守卫」拖进「应用程序」文件夹并运行一次，再开启此选项；\n也可以到「系统设置 → 通用 → 登录项与扩展」中手动添加。\n\n错误信息：\(error.localizedDescription)"
                alert.runModal()
            }
        }
        launchAtLogin = currentLaunchAtLogin()
    }

    private func currentLaunchAtLogin() -> Bool {
        if #available(macOS 13.0, *) {
            return SMAppService.mainApp.status == .enabled
        }
        return false
    }

    // MARK: - 打赏支持

    /// 打开展示微信收款码的打赏窗口（独立窗口，方便用手机扫码）
    func showDonate() {
        closePanel()
        if let window = donateWindow {
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            return
        }
        let host = NSHostingController(rootView: DonateView { [weak self] in
            self?.donateWindow?.close()
        })
        // 先按 SwiftUI 内容的实际尺寸建窗口再居中，避免先以 1×32 的初始尺寸弹出再跳变
        let fit = host.view.fittingSize
        let contentSize = NSSize(width: max(fit.width, 320), height: max(fit.height, 420))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: contentSize),
                              styleMask: [.titled, .closable],
                              backing: .buffered,
                              defer: false)
        window.contentViewController = host
        window.setContentSize(contentSize)
        window.title = "打赏支持"
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        donateWindow = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === donateWindow else { return }
        donateWindow = nil
    }

    func showAbout() {
        closePanel()
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let alert = NSAlert()
        alert.messageText = "音频守卫 AudioGuard \(version)"
        alert.informativeText = """
        一个常驻菜单栏的小工具，专门解决蓝牙耳机 / 有线耳机 / 内置扬声器之间来回乱跳的问题：

        • 新设备接入只发通知，不自动切换默认设备
        • 自动把"输入 + 输出"锁定到同一个设备
        • 点击任意设备即可一键同时切换输入和输出
        • 记住首选设备，可选在它重连后自动恢复
        • 自动更新：启动时及每 6 小时检查 GitHub Releases，发现新版本自动下载校验并重启

        它只调用系统 CoreAudio 接口读取和设置默认设备，不录音、不申请麦克风权限；仅在检查更新时访问 GitHub Releases 接口，不采集任何数据。

        如果它帮到了你，欢迎打赏支持作者持续维护。
        """
        alert.addButton(withTitle: "检查更新")
        alert.addButton(withTitle: "打赏支持")
        alert.addButton(withTitle: "好")
        switch runAlert(alert) {
        case .alertFirstButtonReturn:
            checkForUpdates()
        case .alertSecondButtonReturn:
            showDonate()
        default:
            break
        }
    }

    func quit() {
        NSApp.terminate(nil)
    }

    // MARK: - 界面数据

    var outputDevice: AudioDeviceInfo? { device(outputID) }
    var inputDevice: AudioDeviceInfo? { device(inputID) }

    var sortedDevices: [AudioDeviceInfo] {
        devices
            .filter { !hiddenUIDs.contains($0.uid) || isCurrent($0) }
            .sorted { a, b in
                if a.hasOutput != b.hasOutput { return a.hasOutput && !b.hasOutput }
                return a.name.localizedCompare(b.name) == .orderedAscending
            }
    }

    func isCurrent(_ d: AudioDeviceInfo) -> Bool {
        if d.hasOutput && d.hasInput { return d.outputID == outputID && d.inputID == inputID }
        if d.hasOutput { return d.outputID == outputID }
        return d.inputID == inputID
    }

    /// 仅作为当前默认输出（输入在别的设备上）
    func isCurrentOutput(_ d: AudioDeviceInfo) -> Bool {
        guard let outID = d.outputID else { return false }
        return outID == outputID
    }

    /// 仅作为当前默认输入
    func isCurrentInput(_ d: AudioDeviceInfo) -> Bool {
        guard let inID = d.inputID else { return false }
        return inID == inputID
    }

    /// 仅供离屏渲染预览使用
    func debugSetState(devices: [AudioDeviceInfo], output: AudioDeviceID, input: AudioDeviceID,
                       preferred: String?, autoRestore: Bool = false) {
        self.devices = devices
        self.outputID = output
        self.inputID = input
        self.preferredUID = preferred
        self.autoRestore = autoRestore
    }

    func deviceName(forUID uid: String) -> String? {
        devices.first(where: { $0.uid == uid })?.name
    }

    var isMismatch: Bool {
        guard let outDev = device(outputID), outDev.hasInput, let wantInput = outDev.inputID else { return false }
        guard inputID != wantInput else { return false }
        if inputOnlyOverride, let inDev = device(inputID), !inDev.hasOutput { return false }
        return true
    }

    // MARK: - 状态栏图标

    private func rebuildAndUpdate() {
        updateStatusIcon()
    }

    private func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        let outDev = device(outputID)
        let symbol = (outDev?.isBluetooth ?? false) ? "headphones" : "hifispeaker.2.fill"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "音频守卫")
        image?.isTemplate = true
        button.image = image
        let outName = outDev?.name ?? "无"
        let inName = device(inputID)?.name ?? "无"
        button.toolTip = "音频守卫\n输出：\(outName)\n输入：\(inName)"
    }

    // MARK: - 辅助

    private func device(_ id: AudioDeviceID) -> AudioDeviceInfo? {
        devices.first(where: { $0.outputID == id || $0.inputID == id })
    }
}

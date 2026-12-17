import Foundation
import CoreAudio

/// 逻辑音频设备：把同一物理设备被系统拆成的"仅输入 + 仅输出"两条记录合并成一条，
/// 这样点击一次就能把输入和输出同时切过去。
struct AudioDeviceInfo: Equatable {
    let uid: String
    let name: String
    let outputID: AudioDeviceID?
    let inputID: AudioDeviceID?
    let transport: UInt32

    var hasInput: Bool { inputID != nil }
    var hasOutput: Bool { outputID != nil }

    var isBluetooth: Bool {
        transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
    }

    var capabilityText: String {
        if hasInput && hasOutput { return "输入 + 输出" }
        return hasOutput ? "仅输出" : "仅输入"
    }

    /// 界面使用的 SF Symbol 图标
    var sfSymbol: String {
        if isBluetooth { return "headphones" }
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            return hasOutput ? "hifispeaker.fill" : "mic.fill"
        case kAudioDeviceTransportTypeUSB:
            return hasOutput ? "headphones" : "mic.fill"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            return "display"
        case kAudioDeviceTransportTypeAirPlay:
            return "airplayaudio"
        case kAudioDeviceTransportTypeAggregate:
            return "square.stack.3d.up.fill"
        case kAudioDeviceTransportTypeThunderbolt:
            return "bolt.fill"
        case kAudioDeviceTransportTypeVirtual:
            return "waveform"
        default:
            return hasOutput ? "speaker.wave.2.fill" : "mic.fill"
        }
    }

    var icon: String {
        if isBluetooth { return "🎧" }
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            return hasOutput ? "🔊" : "🎙️"
        case kAudioDeviceTransportTypeUSB:
            return "🔌"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort:
            return "📺"
        case kAudioDeviceTransportTypeAirPlay:
            return "📡"
        case kAudioDeviceTransportTypeAggregate:
            return "🧩"
        case kAudioDeviceTransportTypeThunderbolt:
            return "⚡️"
        default:
            return hasOutput ? "🔈" : "🎙️"
        }
    }
}

struct AudioSnapshot {
    let devices: [AudioDeviceInfo]
    let output: AudioDeviceID
    let input: AudioDeviceID
}

/// 只读取和切换系统默认设备，不抓取任何音频数据，因此不需要麦克风权限。
final class AudioCenter {
    private let systemObject = AudioObjectID(kAudioObjectSystemObject)
    private var listenerTokens: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []

    // MARK: - 读取

    func snapshot() -> AudioSnapshot {
        let devices = readDevices()
        let out = getUInt32(systemObject, selector: kAudioHardwarePropertyDefaultOutputDevice)
        let inp = getUInt32(systemObject, selector: kAudioHardwarePropertyDefaultInputDevice)
        return AudioSnapshot(devices: devices, output: AudioDeviceID(out), input: AudioDeviceID(inp))
    }

    func readDevices() -> [AudioDeviceInfo] {
        struct RawDevice {
            let id: AudioDeviceID
            let uid: String
            let name: String
            let hasInput: Bool
            let hasOutput: Bool
            let transport: UInt32
        }

        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &addr, 0, nil, &size) == noErr, size > 0 else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(systemObject, &addr, 0, nil, &size, &ids) == noErr else {
            return []
        }

        var raw: [RawDevice] = []
        for id in ids {
            // 设备是否仍然在线
            guard getUInt32(id, selector: kAudioDevicePropertyDeviceIsAlive) != 0 else { continue }
            // 系统隐藏设备（例如内部聚合设备）不展示
            if getUInt32(id, selector: kAudioDevicePropertyIsHidden) != 0 { continue }

            let uid = getString(id, selector: kAudioDevicePropertyDeviceUID) ?? "unknown-\(id)"
            if uid.contains("CADefaultDeviceAggregate") { continue }
            let name = getString(id, selector: kAudioObjectPropertyName) ?? "未命名设备"
            let transport = getUInt32(id, selector: kAudioDevicePropertyTransportType)

            // 1) 虚拟声卡、远程屏幕/串流音频端点不是真实可用的音频硬件，不展示
            guard isRealAudioTransport(transport) else { continue }

            // 2) 按真实能力判断：该方向必须有可用的输出/输入通道、能被设为默认设备，
            //    且音频流终端类型是已知的扬声器/耳机/麦克风等（显示器 HDMI 端点常报告 0 = 未知）
            let isAggregate = transport == kAudioDeviceTransportTypeAggregate
                || transport == kAudioDeviceTransportTypeAutoAggregate
            let outChannels = channelCount(id, scope: kAudioDevicePropertyScopeOutput)
            let inChannels = channelCount(id, scope: kAudioDevicePropertyScopeInput)
            let canDefaultOutput = getUInt32(id, selector: kAudioDevicePropertyDeviceCanBeDefaultDevice,
                                             scope: kAudioDevicePropertyScopeOutput) != 0
            let canDefaultInput = getUInt32(id, selector: kAudioDevicePropertyDeviceCanBeDefaultDevice,
                                            scope: kAudioDevicePropertyScopeInput) != 0
            let outTerminals = terminalTypes(id, scope: kAudioDevicePropertyScopeOutput)
            let inTerminals = terminalTypes(id, scope: kAudioDevicePropertyScopeInput)

            let hasOutput = outChannels > 0 && canDefaultOutput
                && (isAggregate || outTerminals.contains(where: { $0 != 0 }))
            let hasInput = inChannels > 0 && canDefaultInput
                && (isAggregate || inTerminals.contains(where: { $0 != 0 }))
            guard hasInput || hasOutput else { continue }

            raw.append(RawDevice(id: id, uid: uid, name: name,
                                 hasInput: hasInput, hasOutput: hasOutput, transport: transport))
        }

        // 合并同名、同传输方式、方向互补的两条记录（例如 "Realtek USB2.0 Audio" 的输入与输出）
        var used = [Bool](repeating: false, count: raw.count)
        var merged: [AudioDeviceInfo] = []
        for i in raw.indices {
            if used[i] { continue }
            let a = raw[i]

            // 只有"纯输入"或"纯输出"才尝试配对
            if a.hasInput != a.hasOutput {
                for j in raw.indices where j != i && !used[j] {
                    let b = raw[j]
                    if b.hasInput != b.hasOutput,
                       b.name == a.name,
                       b.transport == a.transport,
                       b.hasInput != a.hasInput {
                        used[i] = true
                        used[j] = true
                        let inDev = a.hasInput ? a : b
                        let outDev = a.hasOutput ? a : b
                        merged.append(AudioDeviceInfo(uid: outDev.uid,
                                                      name: a.name,
                                                      outputID: outDev.id,
                                                      inputID: inDev.id,
                                                      transport: a.transport))
                        break
                    }
                }
                if used[i] { continue }
            }

            used[i] = true
            merged.append(AudioDeviceInfo(uid: a.uid,
                                          name: a.name,
                                          outputID: a.hasOutput ? a.id : nil,
                                          inputID: a.hasInput ? a.id : nil,
                                          transport: a.transport))
        }
        return merged
    }

    // MARK: - 切换

    @discardableResult
    func setDefault(_ id: AudioDeviceID, input: Bool) -> Bool {
        guard id != 0 else { return false }
        var addr = address(input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
        var dev = id
        let status = AudioObjectSetPropertyData(systemObject,
                                                &addr,
                                                0,
                                                nil,
                                                UInt32(MemoryLayout<AudioDeviceID>.size),
                                                &dev)
        return status == noErr
    }

    // MARK: - 监听

    func startListening(_ handler: @escaping () -> Void) {
        addListener(kAudioHardwarePropertyDevices, handler)
        addListener(kAudioHardwarePropertyDefaultOutputDevice, handler)
        addListener(kAudioHardwarePropertyDefaultInputDevice, handler)
    }

    private func addListener(_ selector: AudioObjectPropertySelector, _ handler: @escaping () -> Void) {
        var addr = address(selector)
        let block: AudioObjectPropertyListenerBlock = { _, _ in handler() }
        let status = AudioObjectAddPropertyListenerBlock(systemObject, &addr, DispatchQueue.main, block)
        if status == noErr {
            listenerTokens.append((addr, block))
        }
    }

    // MARK: - 底层工具

    private func address(_ selector: AudioObjectPropertySelector,
                         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector,
                                   mScope: scope,
                                   mElement: kAudioObjectPropertyElementMain)
    }

    private func getUInt32(_ objectID: AudioObjectID,
                           selector: AudioObjectPropertySelector,
                           scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> UInt32 {
        var addr = address(selector, scope: scope)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, &value)
        return status == noErr ? value : 0
    }

    private func getString(_ objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> String? {
        var addr = address(selector)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(objectID, &addr, 0, nil, &size, &value)
        guard status == noErr, let v = value else { return nil }
        return v.takeRetainedValue() as String
    }

    /// 真实音频硬件/无线音频的传输方式；虚拟声卡与远程串流端点不算
    private func isRealAudioTransport(_ transport: UInt32) -> Bool {
        switch transport {
        case kAudioDeviceTransportTypeVirtual,
             fourCC("rscr"), // RemoteScreen（旧版 SDK 没有对应常量，用四字符码兼容）
             fourCC("rstr"): // RemoteStreaming
            return false
        default:
            return true
        }
    }

    private func fourCC(_ text: String) -> UInt32 {
        text.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    /// 某一方向上可用的声道总数（基于 StreamConfiguration，比只看 stream 数量更准确）
    private func channelCount(_ id: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var addr = address(kAudioDevicePropertyStreamConfiguration, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw) == noErr else { return 0 }
        let abl = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return abl.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    /// 某一方向所有音频流的终端类型（'spkr' 扬声器 / 'hdph' 耳机 / 'micr' 麦克风 等；0 表示未知）
    private func terminalTypes(_ id: AudioDeviceID, scope: AudioObjectPropertyScope) -> [UInt32] {
        var addr = address(kAudioDevicePropertyStreams, scope: scope)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr, size > 0 else { return [] }
        let count = Int(size) / MemoryLayout<AudioStreamID>.size
        var streams = [AudioStreamID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &streams) == noErr else { return [] }
        return streams.compactMap { stream in
            var tAddr = AudioObjectPropertyAddress(mSelector: kAudioStreamPropertyTerminalType,
                                                   mScope: kAudioObjectPropertyScopeGlobal,
                                                   mElement: kAudioObjectPropertyElementMain)
            var value: UInt32 = 0
            var valueSize = UInt32(MemoryLayout<UInt32>.size)
            let status = AudioObjectGetPropertyData(stream, &tAddr, 0, nil, &valueSize, &value)
            return status == noErr ? value : nil
        }
    }
}

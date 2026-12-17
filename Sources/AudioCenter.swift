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

            let hasInput = streamCount(id, scope: kAudioDevicePropertyScopeInput) > 0
            let hasOutput = streamCount(id, scope: kAudioDevicePropertyScopeOutput) > 0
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

    private func getUInt32(_ objectID: AudioObjectID, selector: AudioObjectPropertySelector) -> UInt32 {
        var addr = address(selector)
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

    private func streamCount(_ id: AudioDeviceID, scope: AudioObjectPropertyScope) -> Int {
        var addr = address(kAudioDevicePropertyStreams, scope: scope)
        var size: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size)
        guard status == noErr, size > 0 else { return 0 }
        return Int(size) / MemoryLayout<AudioStreamID>.size
    }
}

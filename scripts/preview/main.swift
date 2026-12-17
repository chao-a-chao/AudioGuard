import AppKit
import SwiftUI
import CoreAudio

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

@MainActor func render(name: String, scheme: ColorScheme, mismatch: Bool, autoRestore: Bool) {
    if mismatch {
        model.debugSetState(devices: devices, output: 104, input: 110, preferred: "u2", autoRestore: autoRestore)
    } else {
        model.debugSetState(devices: devices, output: 104, input: 99, preferred: "u2", autoRestore: autoRestore)
    }
    let bg = scheme == .dark ? Color(white: 0.14) : Color(white: 0.95)
    let content = ContentView(model: model)
        .background(bg)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(16)
        .background(bg)
        .environment(\.colorScheme, scheme)
    let renderer = ImageRenderer(content: content)
    renderer.scale = 2.0
    guard let img = renderer.nsImage,
          let tiff = img.tiffRepresentation,
          let rep = NSBitmapImageRep(data: tiff),
          let png = rep.representation(using: .png, properties: [:]) else {
        print("render failed", name)
        return
    }
    let path = "/tmp/ag_preview_\(name).png"
    try! png.write(to: URL(fileURLWithPath: path))
    print("saved", path, rep.pixelsWide, rep.pixelsHigh)
}

MainActor.assumeIsolated {
    render(name: "light", scheme: .light, mismatch: false, autoRestore: false)
    render(name: "dark", scheme: .dark, mismatch: false, autoRestore: false)
    render(name: "mismatch", scheme: .light, mismatch: true, autoRestore: true)
}

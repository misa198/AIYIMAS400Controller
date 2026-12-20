import Foundation
import CoreAudio
import AudioToolbox
import AppKit

enum SpeakerTransport {
    case bluetooth, usb, other

    var title: String {
        switch self {
        case .bluetooth: "Bluetooth"
        case .usb: "USB"
        case .other: "Audio"
        }
    }

    var icon: NSImage? {
        guard self != .other else {
            return NSImage(systemSymbolName: "hifispeaker.fill", accessibilityDescription: title)
        }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let path = NSBezierPath()
            path.lineWidth = 1.5
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            if self == .bluetooth {
                path.move(to: NSPoint(x: 3, y: 13.5))
                path.line(to: NSPoint(x: 14, y: 4.5))
                path.line(to: NSPoint(x: 8.5, y: 1))
                path.line(to: NSPoint(x: 8.5, y: 17))
                path.line(to: NSPoint(x: 14, y: 13.5))
                path.line(to: NSPoint(x: 3, y: 4.5))
            } else {
                path.move(to: NSPoint(x: 9, y: 4))
                path.line(to: NSPoint(x: 9, y: 15))
                path.move(to: NSPoint(x: 9, y: 6))
                path.line(to: NSPoint(x: 4, y: 10))
                path.line(to: NSPoint(x: 4, y: 12))
                path.move(to: NSPoint(x: 9, y: 8))
                path.line(to: NSPoint(x: 14, y: 11))
                path.line(to: NSPoint(x: 14, y: 13))
                NSBezierPath(ovalIn: NSRect(x: 7, y: 0.5, width: 4, height: 4)).fill()
                NSBezierPath(ovalIn: NSRect(x: 2.3, y: 11, width: 3.4, height: 3.4)).fill()
                NSBezierPath(rect: NSRect(x: 12.3, y: 12, width: 3.4, height: 3.4)).fill()
                let arrow = NSBezierPath()
                arrow.move(to: NSPoint(x: 9, y: 18))
                arrow.line(to: NSPoint(x: 6, y: 14))
                arrow.line(to: NSPoint(x: 12, y: 14))
                arrow.close()
                arrow.fill()
            }
            path.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = title
        return image
    }
}

struct SpeakerOutput {
    let id: AudioDeviceID
    let name: String
    let transport: SpeakerTransport
    let volume: Float?
    let mute: Bool?

    static func find() -> SpeakerOutput? {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        let result = ids.withUnsafeMutableBytes { AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, $0.baseAddress!) }
        guard result == noErr else { return nil }
        // Prefer the selected macOS output when both S400 connections exist.
        if let defaultOutput: AudioDeviceID = read(AudioObjectID(kAudioObjectSystemObject),
                kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal, initial: 0),
           let index = ids.firstIndex(of: defaultOutput) {
            ids.remove(at: index)
            ids.insert(defaultOutput, at: 0)
        }
        for id in ids {
            var name: CFString = "" as CFString
            var nameSize = UInt32(MemoryLayout<CFString>.size)
            var nameAddr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
            guard withUnsafeMutablePointer(to: &name, { AudioObjectGetPropertyData(id, &nameAddr, 0, nil, &nameSize, $0) }) == noErr else { continue }
            let label = name as String
            if label.localizedCaseInsensitiveContains("S400") || label == "AIYIMA AUDIO" {
                let vol: Float? = read(id, kAudioHardwareServiceDeviceProperty_VirtualMainVolume, initial: Float(0))
                let muted: UInt32? = read(id, kAudioDevicePropertyMute, initial: UInt32(0))
                let transportType: UInt32? = read(id, kAudioDevicePropertyTransportType,
                                                  scope: kAudioObjectPropertyScopeGlobal, initial: 0)
                let transport: SpeakerTransport
                switch transportType {
                case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: transport = .bluetooth
                case kAudioDeviceTransportTypeUSB: transport = .usb
                default: transport = .other
                }
                return SpeakerOutput(id: id, name: label, transport: transport, volume: vol, mute: muted.map { $0 != 0 })
            }
        }
        return nil
    }

    private static func read<T>(_ id: AudioDeviceID, _ selector: AudioObjectPropertySelector,
                                scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput, initial: T) -> T? {
        var addr = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: 0)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        guard withUnsafeMutableBytes(of: &value, { AudioObjectGetPropertyData(id, &addr, 0, nil, &size, $0.baseAddress!) }) == noErr else { return nil }
        return value
    }

    func setVolume(_ value: Float) throws {
        try set(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, value)
    }

    func setMute(_ value: Bool) throws {
        try set(kAudioDevicePropertyMute, UInt32(value ? 1 : 0))
    }

    private func set<T>(_ selector: AudioObjectPropertySelector, _ value: T) throws {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioDevicePropertyScopeOutput, mElement: 0)
        var copy = value
        let result = withUnsafeBytes(of: &copy) {
            AudioObjectSetPropertyData(id, &address, 0, nil, UInt32($0.count), $0.baseAddress!)
        }
        guard result == noErr else {
            throw ControllerError(message: "Speaker audio setting unavailable (\(result)).")
        }
    }
}

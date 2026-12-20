import Foundation
import IOKit

struct ControllerError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

struct ACPNode: Identifiable {
    var id: UInt8
    var name: String
    var type: UInt16
    var values: [Int16]
    var isEQ: Bool { type == 4 && values.count == 53 }
    var isGain: Bool { type == 15 && values.count == 3 }

    static func activePlaybackGain(in nodes: [ACPNode]) -> ACPNode? {
        let active = nodes.filter { $0.isGain && $0.name.hasPrefix("1:") && $0.values[0] == 1 }
        return active.count == 1 ? active[0] : nil
    }
}

final class ACP {
    private let context: OpaquePointer
    private let device: OpaquePointer
    private let reportSize = 256

    static func connectedUSBDeviceID() -> UInt64? {
        let matching: [String: Any] = [
            "IOProviderClass": "IOUSBHostDevice",
            "IOPropertyMatch": ["idVendor": 0x8888, "idProduct": 0x1717],
        ]
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching as CFDictionary)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var id: UInt64 = 0
        return IORegistryEntryGetRegistryEntryID(service, &id) == KERN_SUCCESS ? id : nil
    }

    init() throws {
        var ctx: OpaquePointer?
        guard libusb_init(&ctx) == 0, let ctx else {
            throw ControllerError(message: "Unable to initialize USB.")
        }
        guard let handle = libusb_open_device_with_vid_pid(ctx, 0x8888, 0x1717) else {
            libusb_exit(ctx)
            throw ControllerError(message: "Connect AIYIMA S400 by USB (8888:1717).")
        }
        guard libusb_claim_interface(handle, 3) == 0 else {
            libusb_close(handle)
            libusb_exit(ctx)
            throw ControllerError(message: "Unable to claim S400 DSP interface 3.")
        }
        context = ctx
        device = handle
    }

    deinit {
        _ = libusb_release_interface(device, 3)
        libusb_close(device)
        libusb_exit(context)
    }

    private func send(_ control: UInt8, _ body: [UInt8]) throws {
        guard body.count <= 251 else { throw ControllerError(message: "ACP packet too long.") }
        var packet: [UInt8] = [0xa5, 0x5a, control, UInt8(body.count)] + body + [0x16]
        packet += Array(repeating: 0, count: reportSize - packet.count)
        let status = packet.withUnsafeMutableBufferPointer {
            libusb_control_transfer(device, 0x21, 9, 0x0200, 3, $0.baseAddress!, UInt16(reportSize), 1000)
        }
        guard status == reportSize else { throw ControllerError(message: "USB write failed (\(status)).") }
    }

    func read(_ control: UInt8, body: [UInt8] = [], selector: UInt8? = nil) throws -> [UInt8] {
        for _ in 0..<5 {
            try send(control, body)
            Thread.sleep(forTimeInterval: 0.015)
            var result = [UInt8](repeating: 0, count: reportSize)
            let size = result.withUnsafeMutableBufferPointer {
                libusb_control_transfer(device, 0xa1, 1, 0x0100, 3, $0.baseAddress!, UInt16(reportSize), 1000)
            }
            guard size > 0 else { continue }
            if let parsed = Self.decode(Array(result.prefix(Int(size))), control: control),
               selector == nil || parsed.first == selector { return parsed }
        }
        throw ControllerError(message: String(format: "No matching ACP response for 0x%02X.", control))
    }

    static func decode(_ data: [UInt8], control: UInt8) -> [UInt8]? {
        let start = data.first == 0 ? 1 : 0
        guard data.count >= start + 5, data[start] == 0xa5,
              data[start+1] == 0x5a, data[start+2] == control else { return nil }
        let end = start + 4 + Int(data[start+3])
        guard end < data.count, data[end] == 0x16 else { return nil }
        return Array(data[(start+4)..<end])
    }

    static func words(_ data: [UInt8]) -> [Int16] {
        stride(from: 0, to: data.count - data.count % 2, by: 2).map {
            Int16(bitPattern: UInt16(data[$0]) | UInt16(data[$0+1]) << 8)
        }
    }

    func nodeValues(_ address: UInt8) throws -> [Int16] {
        let reply = try read(address, selector: 0xff)
        guard reply.count > 1, reply.count % 2 == 1 else {
            throw ControllerError(message: "Invalid DSP parameter response.")
        }
        return Self.words(Array(reply.dropFirst()))
    }

    private func catalogTypes() throws -> [Int16] {
        let list = try read(0x80, body: [0], selector: 0)
        guard list.count >= 2, (1...122).contains(Int(list[1])),
              list.count == 2 + Int(list[1]) * 2 else {
            throw ControllerError(message: "Unsupported DSP catalog format.")
        }
        return Self.words(Array(list.dropFirst(2)))
    }

    private func effectName(_ index: Int) throws -> String {
        let selector = UInt8(index + 1)
        let nameBytes = try read(0x80, body: [selector], selector: selector)
        return String(bytes: nameBytes.dropFirst().prefix { $0 != 0 }, encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "DSP \(index + 1)"
    }

    func discover() throws -> [ACPNode] {
        _ = try read(0x00)
        let types = try catalogTypes()
        var nodes: [ACPNode] = []
        for (index, type) in types.enumerated() where type == 4 || type == 15 {
            let address = UInt8(0x81 + index)
            let name = try effectName(index)
            let values = try nodeValues(address)
            let node = ACPNode(id: address, name: name, type: UInt16(type), values: values)
            if node.isEQ || node.isGain { nodes.append(node) }
        }
        return nodes
    }

    func setSpeakerGain(_ expected: ACPNode, volume: Double? = nil, mute: Bool? = nil) throws -> ACPNode {
        guard var gain = ACPNode.activePlaybackGain(in: try discover()),
              gain.id == expected.id, gain.name == expected.name else {
            throw ControllerError(message: "Speaker input changed. Refresh the DSP.")
        }
        if let volume {
            guard (0...1).contains(volume) else { throw ControllerError(message: "Invalid speaker volume.") }
            gain.values[2] = Int16((volume * 4096).rounded())
        }
        if let mute { gain.values[1] = mute ? 1 : 0 }
        let fields: [Int] = (volume == nil ? [] : [2]) + (mute == nil ? [] : [1])
        return try apply(gain, speakerGainFields: fields)
    }

    func apply(_ node: ACPNode, speakerGainFields: [Int]? = nil) throws -> ACPNode {
        // Confirm the device still reports the same schema before sending a write.
        let types = try catalogTypes()
        let index = Int(node.id) - 0x81
        guard index >= 0, index < types.count, types[index] == Int16(node.type),
              node.isEQ || node.isGain,
              try nodeValues(node.id).count == node.values.count else {
            throw ControllerError(message: "DSP schema changed. Discover the device again.")
        }
        let original = try nodeValues(node.id)
        if speakerGainFields != nil && original[0] != 1 {
            throw ControllerError(message: "Speaker input changed. Refresh the DSP.")
        }
        let desired = node.values
        let changes = (speakerGainFields ?? Array(desired.indices)).filter { desired[$0] != original[$0] && !(node.isEQ && $0 == 2) }

        func write(_ values: [Int16], indexes: [Int]) throws {
            // Set the band enable flags last, after configuring its frequency and Q.
            let ordered = indexes.filter { !(node.isEQ && $0 >= 3 && ($0-3) % 5 == 0) }
                + indexes.filter { node.isEQ && $0 >= 3 && ($0-3) % 5 == 0 }
            for index in ordered {
                let value = UInt16(bitPattern: values[index])
                try send(node.id, [UInt8(index), UInt8(truncatingIfNeeded: value), UInt8(value >> 8)])
            }
        }

        do {
            try write(desired, indexes: changes)
            var verified = node
            verified.values = try nodeValues(node.id)
            guard (speakerGainFields ?? changes).allSatisfy({ verified.values[$0] == desired[$0] }) else {
                throw ControllerError(message: "DSP readback differed from the request.")
            }
            if speakerGainFields != nil && verified.values[0] != 1 {
                throw ControllerError(message: "Speaker input changed. Refresh the DSP.")
            }
            return verified
        } catch {
            try? write(original, indexes: changes)
            throw error
        }
    }

    private func capturePresetBlocks(_ blocks: [PresetBlock]) throws -> [UInt8: [UInt8]] {
        let types = try catalogTypes()
        var result: [UInt8: [UInt8]] = [:]
        for block in blocks {
            let index = Int(block.address) - 0x81
            guard index >= 0, index < types.count, types[index] == Int16(block.type),
                  try effectName(index) == block.name else {
                throw ControllerError(message: "S400 preset catalog mismatch: \(block.name).")
            }
            let reply = try read(block.address, selector: 0xff)
            guard reply.count == (try block.payload()).count else {
                throw ControllerError(message: "S400 preset parameter length changed: \(block.name).")
            }
            result[block.address] = reply
        }
        return result
    }

    func currentPreset(_ library: PresetLibrary) throws -> SpeakerPreset? {
        let reference = library.blocks[.music] ?? []
        let current = try capturePresetBlocks(reference)
        for mode in SpeakerPreset.allCases {
            guard let blocks = library.blocks[mode] else { continue }
            if try blocks.allSatisfy({ current[$0.address] == (try $0.payload()) }) { return mode }
        }
        return nil
    }

    private func writePresetBlock(_ address: UInt8, payload: [UInt8]) throws {
        try send(address, payload)
        Thread.sleep(forTimeInterval: 0.04)
        for _ in 0..<3 {
            if try read(address, selector: 0xff) == payload { return }
            Thread.sleep(forTimeInterval: 0.05)
        }
        throw ControllerError(message: String(format: "Preset readback mismatch at 0x%02X.", address))
    }

    func applyPreset(_ mode: SpeakerPreset, library: PresetLibrary) throws {
        guard let blocks = library.blocks[mode] else {
            throw ControllerError(message: "Preset unavailable.")
        }
        let original = try capturePresetBlocks(blocks)
        var touched: [UInt8] = []
        do {
            for block in blocks {
                let desired = try block.payload()
                if original[block.address] == desired { continue }
                touched.append(block.address)
                try writePresetBlock(block.address, payload: desired)
            }
            let verified = try capturePresetBlocks(blocks)
            guard try blocks.allSatisfy({ verified[$0.address] == (try $0.payload()) }) else {
                throw ControllerError(message: "Preset final verification failed.")
            }
        } catch {
            var failed: [String] = []
            for address in touched.reversed() {
                guard let payload = original[address] else { continue }
                do { try writePresetBlock(address, payload: payload) }
                catch { failed.append(String(format: "0x%02X", address)) }
            }
            if !failed.isEmpty {
                throw ControllerError(message: "Preset failed; restore also failed for \(failed.joined(separator: ", ")). Reload DSP.")
            }
            throw ControllerError(message: "\(error.localizedDescription) Original DSP settings restored.")
        }
    }

}

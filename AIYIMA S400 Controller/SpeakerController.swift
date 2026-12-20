import Foundation
import Combine

@MainActor
final class SpeakerController: ObservableObject {
    @Published private(set) var speaker: SpeakerOutput?
    @Published var volume = 0.0
    @Published var nodes: [ACPNode] = []
    @Published var selected: UInt8?
    @Published private(set) var status = "Connect the USB DAC and read the DSP."
    @Published private(set) var busy = false
    @Published var bass = 0.0
    @Published var treble = 0.0
    @Published private(set) var activePreset: SpeakerPreset?
    @Published private(set) var usbConnected = false

    let ble = BluetoothScan()
    private var basePreset: SpeakerPreset?
    private var loaded = false
    private static let dspQueue = DispatchQueue(label: "local.s400.dsp", qos: .userInitiated)

    func loadOnce() {
        guard !loaded else { return }
        loaded = true
        refreshAudio()
        discover()
    }

    func action(_ work: () throws -> Void) {
        do { try work() } catch { status = error.localizedDescription }
    }

    func refreshAudio() {
        speaker = SpeakerOutput.find()
        volume = Double(speaker?.volume ?? 0)
    }

    func setPlaybackVolume() {
        action {
            try speaker?.setVolume(Float(volume))
        }
        refreshAudio()
    }

    func discover() {
        guard !busy else { return }
        busy = true; status = "Reading S400 USB DSP…"
        Self.dspQueue.async { [self] in
            let result = Result {
                let acp = try ACP()
                let found = try acp.discover()
                let mode = try? acp.currentPreset(PresetLibrary())
                return (found, mode)
            }
            DispatchQueue.main.async { [self] in
                busy = false
                switch result {
                case .success(let (found, mode)):
                    nodes = found
                    usbConnected = true
                    activePreset = mode
                    if let mode { basePreset = mode; bass = 0; treble = 0 }
                    if !found.contains(where: { $0.id == selected }) { selected = found.first(where: { $0.isEQ })?.id ?? found.first?.id }
                    status = "USB DSP connected • \(found.count) EQ/gain blocks"
                case .failure(let error): nodes = []; selected = nil; activePreset = nil; usbConnected = false; status = error.localizedDescription
                }
                refreshAudio()
            }
        }
    }

    func applyFactoryPreset(_ mode: SpeakerPreset) {
        guard !busy else { return }
        busy = true
        status = "Applying AIYIMA \(mode.title)…"
        Self.dspQueue.async { [self] in
            let result = Result {
                let acp = try ACP()
                let library = try PresetLibrary()
                try acp.applyPreset(mode, library: library)
                return try acp.discover()
            }
            DispatchQueue.main.async { [self] in
                busy = false
                switch result {
                case .success(let found):
                    nodes = found
                    usbConnected = true
                    activePreset = mode
                    basePreset = mode
                    bass = 0
                    treble = 0
                    status = "AIYIMA \(mode.title) • 10 DSP blocks verified"
                case .failure(let error):
                    activePreset = nil
                    status = error.localizedDescription
                }
            }
        }
    }

    func apply(_ node: ACPNode) {
        guard !busy else { return }
        if node.isEQ {
            for band in 0..<10 where node.values[3+band*5] != 0 {
                let i = 3+band*5
                guard (0...6).contains(node.values[i+1]), (20...20000).contains(node.values[i+2]),
                      (51...20000).contains(node.values[i+3]), (-4608...4608).contains(node.values[i+4]) else {
                    status = "Invalid active EQ band \(band+1)."; return
                }
            }
        }
        busy = true; status = "Applying \(node.name)…"
        Self.dspQueue.async { [self] in
            let result = Result {
                let acp = try ACP()
                let verified = try acp.apply(node)
                let mode = try? acp.currentPreset(PresetLibrary())
                return (verified, mode)
            }
            DispatchQueue.main.async { [self] in
                busy = false
                switch result {
                case .success(let (verified, mode)):
                    activePreset = mode
                    if let index = nodes.firstIndex(where: { $0.id == verified.id }) { nodes[index] = verified }
                    status = "Verified DSP readback • \(verified.name)"
                case .failure(let error): status = error.localizedDescription
                }
            }
        }
    }

    func applyTone() {
        guard var node = nodes.first(where: { $0.isEQ && $0.name.contains("Pre EQ") }) else { return }
        node.values[0] = 1
        // Band 8 is inactive or a zero-gain peak in all three captured modes.
        // Band 10 is inactive in all three modes.
        let settings: [(Int, Double, Int16, Int16)] = [(7, bass, 1, 120), (9, treble, 2, 9000)]
        let captured = (try? PresetLibrary()).flatMap { library in
            basePreset.flatMap { library.blocks[$0]?.first(where: { $0.address == node.id }) }
        }.flatMap { try? $0.payload() }.map { ACP.words(Array($0.dropFirst())) }
        for (band, gain, filter, frequency) in settings {
            let i = 3 + band*5
            if gain == 0, let captured {
                node.values.replaceSubrange(i..<i+5, with: captured[i..<i+5])
                continue
            }
            node.values[i] = gain == 0 ? 0 : 1
            node.values[i+1] = filter
            node.values[i+2] = frequency
            node.values[i+3] = 717
            node.values[i+4] = Int16(gain * 256)
        }
        apply(node)
    }
}

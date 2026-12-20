import Foundation
import Combine

@MainActor
final class SpeakerController: ObservableObject {
    @Published private(set) var speaker: SpeakerOutput?
    @Published var volume = 0.0
    @Published private(set) var volumeGain: ACPNode?
    @Published var nodes: [ACPNode] = []
    @Published var selected: UInt8?
    @Published private(set) var status = "Connect the USB DAC and read the DSP."
    @Published private(set) var busy = false
    @Published var bass = 0.0
    @Published var treble = 0.0
    @Published private(set) var activePreset: SpeakerPreset?
    @Published private(set) var usbConnected = false

    var canAdjustVolume: Bool { usbConnected && volumeGain != nil && !busy }

    let ble = BluetoothScan()
    private var basePreset: SpeakerPreset?
    private var loaded = false
    private var usbDeviceID: UInt64?
    private var usbMonitor: AnyCancellable?
    private static let dspQueue = DispatchQueue(label: "local.s400.dsp", qos: .userInitiated)

    func loadOnce() {
        guard !loaded else { return }
        loaded = true
        refreshAudio()
        usbDeviceID = ACP.connectedUSBDeviceID()
        if usbDeviceID != nil { discover() }
        usbMonitor = Timer.publish(every: 1, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            self?.checkUSBConnection()
        }
    }

    private func checkUSBConnection() {
        guard !busy else { return }
        let current = ACP.connectedUSBDeviceID()
        guard current != usbDeviceID else { return }
        usbDeviceID = current
        usbConnected = false
        nodes = []
        selected = nil
        activePreset = nil
        basePreset = nil
        bass = 0
        treble = 0
        refreshSpeakerVolume()
        refreshAudio()
        if current != nil {
            discover()
        } else {
            status = "Connect the S400 by USB to control speaker volume and DSP."
        }
    }

    func refreshAudio() {
        speaker = SpeakerOutput.find()
    }

    private func refreshSpeakerVolume() {
        volumeGain = ACPNode.activePlaybackGain(in: nodes)
        volume = min(1, max(0, Double(volumeGain?.values[2] ?? 0) / 4096))
    }

    func setSpeakerVolume() {
        updateSpeakerGain(volume: volume)
    }

    func toggleSpeakerMute() {
        guard let volumeGain else { return }
        updateSpeakerGain(mute: volumeGain.values[1] == 0)
    }

    private func updateSpeakerGain(volume: Double? = nil, mute: Bool? = nil) {
        checkUSBConnection()
        guard canAdjustVolume, let volumeGain else { return }
        busy = true
        status = "Updating speaker volume…"
        Self.dspQueue.async { [self] in
            let result = Result {
                try ACP().setSpeakerGain(volumeGain, volume: volume, mute: mute)
            }
            DispatchQueue.main.async { [self] in
                busy = false
                defer { checkUSBConnection() }
                switch result {
                case .success(let verified):
                    if let index = nodes.firstIndex(where: { $0.id == verified.id }) { nodes[index] = verified }
                    self.volumeGain = verified
                    self.volume = min(1, max(0, Double(verified.values[2]) / 4096))
                    status = "Speaker volume verified • \(verified.name)"
                case .failure(let error):
                    self.volumeGain = nil
                    self.volume = 0
                    status = "\(error.localizedDescription) Refresh the DSP."
                }
            }
        }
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
                defer { checkUSBConnection() }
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
                refreshSpeakerVolume()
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
                defer { checkUSBConnection() }
                switch result {
                case .success(let found):
                    nodes = found
                    usbConnected = true
                    activePreset = mode
                    basePreset = mode
                    bass = 0
                    treble = 0
                    refreshSpeakerVolume()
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
                defer { checkUSBConnection() }
                switch result {
                case .success(let (verified, mode)):
                    activePreset = mode
                    if let index = nodes.firstIndex(where: { $0.id == verified.id }) { nodes[index] = verified }
                    if verified.isGain { refreshSpeakerVolume() }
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

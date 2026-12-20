import Foundation

enum SpeakerPreset: String, CaseIterable {
    case music, movie, dialog

    var title: String { rawValue.capitalized }
}

struct PresetBlock: Decodable {
    let address: UInt8
    let type: UInt16
    let name: String
    let raw: String?

    func payload() throws -> [UInt8] {
        guard let raw, raw.count.isMultiple(of: 2) else {
            throw ControllerError(message: "Invalid preset block: \(name).")
        }
        let chars = Array(raw)
        var bytes: [UInt8] = []
        for index in stride(from: 0, to: chars.count, by: 2) {
            guard let value = UInt8(String(chars[index...index+1]), radix: 16) else {
                throw ControllerError(message: "Invalid preset bytes: \(name).")
            }
            bytes.append(value)
        }
        guard bytes.first == 0xff, bytes.count <= 251 else {
            throw ControllerError(message: "Invalid preset payload: \(name).")
        }
        return bytes
    }
}

struct PresetLibrary {
    let blocks: [SpeakerPreset: [PresetBlock]]

    init() throws {
        var captures: [SpeakerPreset: [UInt8: PresetBlock]] = [:]
        for mode in SpeakerPreset.allCases {
            guard let url = (Bundle.main.url(forResource: mode.rawValue, withExtension: "json", subdirectory: "Presets") ?? Bundle.main.url(forResource: mode.rawValue, withExtension: "json")) else {
                throw ControllerError(message: "Missing captured preset: \(mode.title).")
            }
            let decoded = try JSONDecoder().decode([String: PresetBlock].self, from: Data(contentsOf: url))
            captures[mode] = Dictionary(uniqueKeysWithValues: decoded.values.map { ($0.address, $0) })
        }
        let music = captures[.music] ?? [:]
        // Only write blocks that differed between the three confirmed hardware captures.
        let changed = music.keys.sorted().filter { address in
            let values = SpeakerPreset.allCases.compactMap { captures[$0]?[address]?.raw }
            return values.count == SpeakerPreset.allCases.count && Set(values).count > 1
        }
        let verifiedAddresses: [UInt8] = [0x8b, 0x8c, 0x8d, 0x8e, 0x8f, 0x91, 0x92, 0x93, 0x99, 0x9a]
        guard changed == verifiedAddresses else {
            throw ControllerError(message: "Captured preset catalog is inconsistent.")
        }
        var parsed: [SpeakerPreset: [PresetBlock]] = [:]
        for mode in SpeakerPreset.allCases {
            parsed[mode] = try changed.map { address in
                guard let reference = music[address],
                      let block = captures[mode]?[address],
                      block.type == reference.type, block.name == reference.name,
                      try block.payload().count == reference.payload().count else {
                    throw ControllerError(message: "Preset schema mismatch.")
                }
                return block
            }
        }
        blocks = parsed
    }
}

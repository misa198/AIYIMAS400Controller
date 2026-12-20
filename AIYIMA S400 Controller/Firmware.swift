import Foundation

struct Prompt: Identifiable {
    let id: Int
    let name: String
    let start: Int
    let size: Int
}

struct Firmware {
    var data: Data
    let prompts: [Prompt]

    static func crc(_ bytes: Data) -> UInt16 {
        var crc: UInt16 = 0
        for byte in bytes {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 { crc = (crc & 0x8000) != 0 ? (crc << 1) ^ 0x1021 : crc << 1 }
        }
        return crc
    }

    init(url: URL) throws {
        let bytes = try Data(contentsOf: url)
        guard bytes.count > 10, bytes.prefix(4) == Data([0x4d,0x56,0xb1,0x58]),
              bytes.suffix(2) == Data([0,0]) else { throw ControllerError(message: "Unsupported MVAX format.") }
        func word(_ i: Int) -> Int {
            (0..<4).reduce(0) { $0 | (Int(bytes[i+$1]) << (8 * $1)) }
        }
        guard Int(Self.crc(Data(bytes.dropLast(4)))) == word(bytes.count-4) else {
            throw ControllerError(message: "Firmware CRC mismatch.")
        }
        var cursor = 5
        var resources: [Prompt] = []
        for _ in 0..<Int(bytes[4]) {
            guard cursor + 5 <= bytes.count-4 else { throw ControllerError(message: "Invalid firmware record.") }
            let type = bytes[cursor]
            let length = word(cursor+1)
            let end = cursor + 5 + length
            guard end <= bytes.count-4 else { throw ControllerError(message: "Invalid firmware record length.") }
            if type == 4, length >= 13 {
                let base = cursor+9
                guard bytes[base..<base+4] == Data("MVUB".utf8) else { throw ControllerError(message: "No MVUB resources.") }
                let count = Int(bytes[base+8])
                guard base+9+count*16 <= end else { throw ControllerError(message: "Invalid prompt table.") }
                for i in 0..<count {
                    let p = base+9+i*16
                    let name = String(decoding: bytes[p..<p+8], as: UTF8.self).trimmingCharacters(in: .whitespaces)
                    let start = base+word(p+8)
                    let size = word(p+12)
                    guard start >= base+9+count*16, size > 0, start+size <= end else {
                        throw ControllerError(message: "Invalid prompt data.")
                    }
                    resources.append(Prompt(id: i, name: name, start: start, size: size))
                }
            }
            cursor = end
        }
        guard cursor == bytes.count-4, !resources.isEmpty else { throw ControllerError(message: "No valid prompt table.") }
        data = bytes
        prompts = resources
    }

    func audio(_ prompt: Prompt) -> Data { Data(data[prompt.start..<prompt.start+prompt.size]) }

    func encodeAudio(_ url: URL, prompt: Prompt) throws -> Data {
        let original = audio(prompt)
        guard original.count >= 4 else { throw ControllerError(message: "Invalid original audio.") }
        let mpeg1 = original[1] & 0x18 == 0x18
        let rates = mpeg1 ? [44100,48000,32000] : [22050,24000,16000]
        let bitrates = mpeg1 ? [0,32,48,56,64,80,96,112,128,160,192,224,256,320,384] : [0,8,16,24,32,40,48,56,64,80,96,112,128,144,160]
        let rateIndex = Int((original[2] >> 2) & 3)
        let bitrateIndex = Int(original[2] >> 4)
        guard rateIndex < rates.count, bitrateIndex > 0, bitrateIndex < bitrates.count else {
            throw ControllerError(message: "Unsupported MPEG audio format.")
        }
        let rate = rates[rateIndex], bitrate = bitrates[bitrateIndex]
        let frames = Int((Double(prompt.size) / (144000 * Double(bitrate) / Double(rate))).rounded())
        let channels = original[3] & 0xc0 == 0xc0 ? 1 : 2
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mp2")
        defer { try? FileManager.default.removeItem(at: temp) }
        let ffmpeg = "/opt/homebrew/bin/ffmpeg"
        guard FileManager.default.isExecutableFile(atPath: ffmpeg) else { throw ControllerError(message: "Install ffmpeg to convert audio.") }
        for count in [frames, frames-1, frames+1] where count > 0 {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: ffmpeg)
            process.arguments = ["-nostdin", "-v", "error", "-y", "-i", url.path, "-vn", "-af", "apad",
                                 "-ac", String(channels), "-ar", String(rate), "-c:a", "mp2",
                                 "-b:a", "\(bitrate)k", "-frames:a", String(count), "-f", "mp2", temp.path]
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { continue }
            let converted = try Data(contentsOf: temp)
            if converted.count == prompt.size { return converted }
        }
        throw ControllerError(message: "Could not match the original audio slot length.")
    }

    mutating func replace(_ prompt: Prompt, mp2: Data) throws {
        let original = audio(prompt)
        guard mp2.count == prompt.size, mp2.count >= 4,
              mp2[0] == 0xff, (mp2[1] & 0xfe) == (original[1] & 0xfe),
              (mp2[2] & 0xfc) == (original[2] & 0xfc),
              (mp2[3] & 0xc0) == (original[3] & 0xc0) else {
            throw ControllerError(message: "Choose an MP2 with the original MPEG format and exact byte length (\(prompt.size)).")
        }
        data.replaceSubrange(prompt.start..<prompt.start+prompt.size, with: mp2)
        let crc = Self.crc(Data(data.dropLast(4)))
        data[data.count-4] = UInt8(truncatingIfNeeded: crc)
        data[data.count-3] = UInt8(crc >> 8)
    }
}

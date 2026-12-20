import Foundation

struct EQBand: Codable, Equatable {
    var frequency: Double
    var gain: Double
    var q: Double

    var isValid: Bool {
        (20...20_000).contains(frequency) && (-12...12).contains(gain) && (0.1...10).contains(q)
    }

    var rounded: Self {
        Self(frequency: (frequency * 100).rounded() / 100,
             gain: (gain * 100).rounded() / 100,
             q: (q * 100).rounded() / 100)
    }
}

struct EQProfile: Codable, Equatable {
    var bands: [EQBand]

    var isValid: Bool { (1...10).contains(bands.count) && bands.allSatisfy(\.isValid) }

    static let flat = EQProfile(bands: [32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000].map {
        EQBand(frequency: $0, gain: 0, q: 2)
    })
}

enum CustomSlot: UInt8, CaseIterable, Identifiable {
    case first, second, third, fourth

    var id: UInt8 { rawValue }
    var number: Int { 101 + Int(rawValue) }
    var name: String { "Custom \(number)" }
    var group: UInt8 { 6 + rawValue }
    var settingsKey: UInt16 { 0xEF00 + UInt16(rawValue) }
    var metadataKey: UInt16 { 0xEF10 + UInt16(rawValue) }
    var coefficientKey: UInt16 { 0xF27C + UInt16(rawValue) }
}

enum EQError: LocalizedError {
    case invalidProfile
    case device(String)
    case badReply(String)

    var errorDescription: String? {
        switch self {
        case .invalidProfile: return "Check the band frequencies, gains, and Q values before sending this EQ."
        case .device(let message): return message
        case .badReply(let message): return "Unexpected earbud response. \(message)"
        }
    }
}

enum RACE {
    static let nvRead: UInt16 = 0x0A00
    static let nvWrite: UInt16 = 0x0A01
    static let nvReclaim: UInt16 = 0x0A03
    static let relayList: UInt16 = 0x0D00
    static let relayCommand: UInt16 = 0x0D01
    static let realtime: UInt16 = 0x0E03
    static let activeGroup: UInt16 = 0x0901
    static let selectGroup: UInt16 = 0x0900
    static let reload: UInt16 = 0x09FD
    static let build: UInt16 = 0x1E08

    struct EQReply: Encodable, Equatable {
        let enabled: Bool
        let profile: EQProfile
    }

    static func command(_ opcode: UInt16, _ payload: Data = Data()) -> Data {
        var frame = Data([0x05, 0x5A])
        frame.appendLE(UInt16(2 + payload.count))
        frame.appendLE(opcode)
        frame.append(payload)
        return frame
    }

    static func read(_ key: UInt16) -> Data {
        var payload = Data()
        payload.appendLE(key)
        payload.appendLE(UInt16(1000))
        return command(nvRead, payload)
    }

    static func opcode(_ frame: Data) -> UInt16 { frame.uint16(4) }

    static func partnerRelayAddress(in frame: Data) -> UInt16? {
        guard frame.count >= 10, frame.count.isMultiple(of: 2),
              frame.count == Int(frame.uint16(2)) + 4,
              opcode(frame) == relayList else { return nil }
        // A relay destination is a type byte followed by a dynamic ID. Type 5 is the AWS peer.
        let peers = stride(from: 6, to: frame.count, by: 2)
            .map { frame.uint16($0) }.filter { $0 & 0xFF == 0x05 }
        return peers.count == 1 ? peers.first : nil
    }

    static func decodeEQ(_ settings: Data, bandCount: Int) -> EQReply? {
        guard settings.count == 185, settings[0] <= 1, (1...10).contains(bandCount) else { return nil }
        let bands = (0..<bandCount).map { index in
            let offset = 5 + 18 * index
            return EQBand(
                frequency: Double(settings.uint32(offset + 2)) / 100,
                gain: Double(Int32(bitPattern: settings.uint32(offset + 6))) / 100,
                q: Double(settings.uint32(offset + 14)) / 100
            )
        }
        guard bands.allSatisfy({ $0.frequency > 0 && $0.frequency <= 24_000 &&
            abs($0.gain) <= 50 && $0.q > 0 && $0.q <= 50 }) else { return nil }
        return EQReply(enabled: settings[0] == 1, profile: EQProfile(bands: bands))
    }

    static func buildName(_ frame: Data) -> String? {
        frame.dropFirst(6).split(separator: 0)
            .compactMap { String(data: $0, encoding: .ascii) }
            .first { $0.hasPrefix("AB") }
    }
}

struct SlotRecords: Codable, Equatable {
    let settings: Data
    let metadata: Data
    let coefficients: Data

    init(settings: Data, metadata: Data, coefficients: Data) {
        self.settings = settings
        self.metadata = metadata
        self.coefficients = coefficients
    }

    init(_ profile: EQProfile, slot: CustomSlot) throws {
        guard profile.isValid else { throw EQError.invalidProfile }
        let bands = profile.bands.map(\.rounded)
        var settings = Data([1, 0, 0, 0, 0])
        for band in bands {
            settings.append(contentsOf: [1, 2])
            settings.appendLE(UInt32((band.frequency * 100).rounded()))
            settings.appendLE(UInt32(bitPattern: Int32((band.gain * 100).rounded())))
            settings.appendLE(UInt32((band.frequency * 100 / band.q).rounded()))
            settings.appendLE(UInt32((band.q * 100).rounded()))
        }
        for _ in bands.count..<10 {
            settings.append(contentsOf: [0, 2])
            settings.append(Data(repeating: 0, count: 16))
        }
        var metadata = Data()
        for field in [UInt32(slot.number), UInt32(slot.group), 44_100, UInt32(bands.count)] {
            metadata.appendLE(field)
        }
        metadata.appendLE(UInt16(0))
        self.init(settings: settings, metadata: metadata, coefficients: DSP.coefficients(bands))
    }

    var reply: RACE.EQReply? {
        guard metadata.count == 18 else { return nil }
        return RACE.decodeEQ(settings, bandCount: Int(metadata.uint32(12)))
    }
}

enum DSP {
    // Peaking biquads use the Audio EQ Cookbook equations. The Airoha words
    // pack signed Q23 into two little-endian halfwords with eight low zero bits.
    static func coefficients(_ bands: [EQBand]) -> Data {
        var data = Data([2, 0, 0, 0])
        let ordered = bands.enumerated().sorted {
            $0.element.gain == $1.element.gain ? $0.offset < $1.offset : $0.element.gain > $1.element.gain
        }.map(\.element)
        for (sampleID, rate) in [(UInt16(2), 48_000.0), (UInt16(1), 44_100.0)] {
            data.appendLE(sampleID)
            data.appendLE(UInt16(10 * bands.count + 3))
            data.appendLE(UInt16(bands.count))
            data.appendDSPWord(0x6B90_2200)
            let filters = ordered.map { Biquad($0, rate: rate) }
            // Bound the cascade's gain and attenuate before the boosted stages.
            let totalBoost = ordered.reduce(0.0) { $0 + max(0, $1.gain) }
            let headroom = min(1, 4 * pow(10, -totalBoost / 20))
            let stageGain = filters.reduce(1.19 / 32) { $0 * $1.b0 }
            let outputGain = min(stageGain, 1)
            let inputGain = headroom * max(1, stageGain) / 1.19
            for (index, filter) in filters.enumerated() {
                let numeratorScale = index == 0 ? inputGain : 1
                let scale = index == filters.count - 1 ? outputGain : 1
                for value in [filter.b1 * numeratorScale, filter.b2 * numeratorScale,
                              filter.a1, filter.a2, scale] {
                    let quantized = max(-8_388_608, min(8_388_607, floor(value * 8_388_608 + 0.5)))
                    data.appendDSPWord(UInt32(bitPattern: Int32(quantized) << 8))
                }
            }
        }
        return data
    }

    static func response(for bands: [EQBand], rate: Double = 48_000) -> (Double) -> Double {
        let filters = bands.filter(\.isValid).map { Biquad($0, rate: rate) }
        return { frequency in
            let angle = 2 * Double.pi * frequency / rate
            let c1 = cos(angle), s1 = sin(angle)
            let c2 = cos(2 * angle), s2 = sin(2 * angle)
            return filters.reduce(0) { gain, filter in
                let numerator = hypot(1 + 2 * filter.b1 * c1 + filter.b2 * c2,
                                      2 * filter.b1 * s1 + filter.b2 * s2)
                let denominator = hypot(1 + 2 * filter.a1 * c1 + filter.a2 * c2,
                                        2 * filter.a1 * s1 + filter.a2 * s2)
                return gain + 20 * log10(filter.b0 * numerator / denominator)
            }
        }
    }

    private struct Biquad {
        let b0, b1, b2, a1, a2: Double

        init(_ band: EQBand, rate: Double) {
            let angle = 2 * Double.pi * band.frequency / rate
            let amplitude = pow(10, band.gain / 40)
            let alpha = sin(angle) / (2 * band.q)
            let numerator = 1 + alpha * amplitude
            let denominator = 1 + alpha / amplitude
            b0 = numerator / denominator
            b1 = -cos(angle) / numerator
            b2 = (1 - alpha * amplitude) / numerator
            a1 = -cos(angle) / denominator
            a2 = (1 - alpha / amplitude) / denominator
        }
    }
}

extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ number: T) {
        Swift.withUnsafeBytes(of: number.littleEndian) { append(contentsOf: $0) }
    }

    mutating func appendDSPWord(_ word: UInt32) {
        appendLE(UInt16(truncatingIfNeeded: word >> 16))
        appendLE(UInt16(truncatingIfNeeded: word))
    }

    func uint16(_ offset: Int) -> UInt16 { UInt16(self[offset]) | UInt16(self[offset + 1]) << 8 }

    func uint32(_ offset: Int) -> UInt32 {
        UInt32(uint16(offset)) | UInt32(uint16(offset + 2)) << 16
    }
}

struct ReplyBuffer {
    private var bytes = Data()

    mutating func append(_ chunk: Data) -> [Data] {
        bytes.append(chunk)
        var frames = [Data]()
        while let start = bytes.firstIndex(of: 0x05) {
            bytes = Data(bytes[start...])
            guard bytes.count >= 6 else { return frames }
            guard [UInt8(0x5B), 0x5D].contains(bytes[1]) else {
                bytes = Data(bytes.dropFirst())
                continue
            }
            let length = 4 + Int(bytes.uint16(2))
            guard (6...4096).contains(length) else {
                bytes = Data(bytes.dropFirst())
                continue
            }
            guard bytes.count >= length else { return frames }
            frames.append(Data(bytes.prefix(length)))
            bytes = Data(bytes.dropFirst(length))
        }
        bytes.removeAll()
        return frames
    }
}

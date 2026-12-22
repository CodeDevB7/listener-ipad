import Foundation

/// Stereo IMA ADPCM decoder (4:1 compression: 1 byte = 1 stereo frame: low nibble L, high nibble R).
final class StereoIMAAdpcmDecoder {
    private static let indexTable: [Int] = [
        -1, -1, -1, -1, 2, 4, 6, 8,
        -1, -1, -1, -1, 2, 4, 6, 8
    ]

    private static let stepTable: [Int] = [
        7, 8, 9, 10, 11, 12, 13, 14, 16, 17,
        19, 21, 23, 25, 28, 31, 34, 37, 41, 45,
        50, 55, 60, 66, 73, 80, 88, 97, 107, 118,
        130, 143, 157, 173, 190, 209, 230, 253, 279, 307,
        337, 371, 408, 449, 494, 544, 598, 658, 724, 796,
        876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066,
        2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358,
        5894, 6484, 7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899,
        15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767
    ]

    private var predL: Int = 0
    private var idxL: Int = 0
    private var predR: Int = 0
    private var idxR: Int = 0

    func reset() {
        predL = 0
        idxL = 0
        predR = 0
        idxR = 0
    }

    private func decodeNibble(_ nibble: Int, predictor: inout Int, index: inout Int) -> Int16 {
        let step = Self.stepTable[index]
        var diff = step >> 3
        if (nibble & 1) != 0 { diff += step >> 2 }
        if (nibble & 2) != 0 { diff += step >> 1 }
        if (nibble & 4) != 0 { diff += step }
        if (nibble & 8) != 0 {
            predictor -= diff
        } else {
            predictor += diff
        }
        if predictor > 32767 { predictor = 32767 }
        else if predictor < -32768 { predictor = -32768 }

        index += Self.indexTable[nibble & 0x0F]
        if index < 0 { index = 0 }
        else if index > 88 { index = 88 }

        return Int16(predictor)
    }

    /// Decodes N bytes into N stereo Int16 frames (2*N Int16 samples).
    func decode(_ data: Data) -> [Int16] {
        var out = [Int16](repeating: 0, count: data.count * 2)
        for i in 0..<data.count {
            let byte = Int(data[data.startIndex + i])
            let lowNibble = byte & 0x0F
            let highNibble = (byte >> 4) & 0x0F
            out[i * 2] = decodeNibble(lowNibble, predictor: &predL, index: &idxL)
            out[i * 2 + 1] = decodeNibble(highNibble, predictor: &predR, index: &idxR)
        }
        return out
    }
}

import Foundation

/// Bilibili 64-bit AV <-> BV identifier conversion utility.
/// Reference: standard Bilibili base58 XOR encoding (matching PiliPlus `IdUtils`).
public enum BiliIdConverter {
    private static let xorCode: Int64 = 23_442_827_791_579
    private static let maskCode: Int64 = 2_251_799_813_685_247
    private static let maxAid: Int64 = 1 << 51
    private static let base: Int64 = 58
    private static let alphabet: [Character] = Array("FcwAPNKTMug3GV5Lj7EJnHpWsx4tb8haYeviqBz6rkCy12mUSDQX9RdoZf")

    private static let invAlphabet: [Character: Int64] = {
        var map: [Character: Int64] = [:]
        map.reserveCapacity(alphabet.count)
        for (index, ch) in alphabet.enumerated() {
            map[ch] = Int64(index)
        }
        return map
    }()

    /// Converts a positive Bilibili `aid` (av number) into its canonical `BV1...` identifier.
    public static func av2bv(_ aid: Int64) -> String {
        guard aid > 0 && aid < maxAid else { return "" }
        var chars: [Character] = ["B", "V", "1", "0", "0", "0", "0", "0", "0", "0", "0", "0"]
        var bvIndex = 11
        var tmp = (maxAid | aid) ^ xorCode
        while tmp > 0 && bvIndex >= 0 {
            let idx = Int(tmp % base)
            chars[bvIndex] = alphabet[idx]
            bvIndex -= 1
            tmp /= base
        }
        chars.swapAt(3, 9)
        chars.swapAt(4, 7)
        return String(chars)
    }

    /// Converts a Bilibili `BV1...` identifier into its numeric `aid` (av number). Returns 0 if invalid.
    public static func bv2av(_ bvid: String) -> Int64 {
        let trimmed = bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(trimmed)
        guard chars.count == 12,
              chars[0] == "B" || chars[0] == "b",
              chars[1] == "V" || chars[1] == "v",
              chars[2] == "1" else {
            return 0
        }
        var payload = Array(chars[3..<12])
        payload.swapAt(0, 6)
        payload.swapAt(1, 4)
        var tmp: Int64 = 0
        for ch in payload {
            guard let digit = invAlphabet[ch] else { return 0 }
            let (mul, mulOverflow) = tmp.multipliedReportingOverflow(by: base)
            if mulOverflow { return 0 }
            let (sum, addOverflow) = mul.addingReportingOverflow(digit)
            if addOverflow { return 0 }
            tmp = sum
        }
        let aid = (tmp & maskCode) ^ xorCode
        guard aid > 0 && aid < maxAid else { return 0 }
        return aid
    }

    /// Returns a non-empty BV ID, deriving it from `aid` via `av2bv` when `bvid` is empty.
    public static func resolveBvid(bvid: String, aid: Int64) -> String {
        let trimmed = bvid.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            return trimmed
        }
        return aid > 0 ? av2bv(aid) : ""
    }

    /// Returns a positive `aid`, deriving it from `bvid` via `bv2av` when `aid <= 0`.
    public static func resolveAid(bvid: String, aid: Int64) -> Int64 {
        if aid > 0 {
            return aid
        }
        return bv2av(bvid)
    }
}

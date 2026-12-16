import Foundation

/// Transfer function / dynamic range detected from an ISO BMFF `colr` (`nclx`/`nclc`) box.
public enum MP4VideoRange: String, Sendable, Equatable {
    case sdr = "SDR"
    case pq = "PQ"
    case hlg = "HLG"
}

/// Result of inspecting and patching a DASH fMP4 video initialization segment (`init.mp4`)
/// for Apple AVPlayer HLS fMP4 compatibility.
public struct MP4InitInspectionResult: Sendable, Equatable {
    public let patchedData: Data
    public let didRewriteHEVCTag: Bool
    public let detectedVideoRange: MP4VideoRange?

    public init(
        patchedData: Data,
        didRewriteHEVCTag: Bool,
        detectedVideoRange: MP4VideoRange?
    ) {
        self.patchedData = patchedData
        self.didRewriteHEVCTag = didRewriteHEVCTag
        self.detectedVideoRange = detectedVideoRange
    }
}

/// Inspects and patches ISO BMFF video `init.mp4` segments for Apple `AVPlayer` HLS compatibility:
/// 1. Rewrites `hev1` -> `hvc1` and `dvhe` -> `dvh1` sample-entry FourCCs in-place inside `stsd`
///    when an `hvcC` configuration box is already present (required by Apple's HLS fMP4 demuxer).
/// 2. Reads `colr` (`nclx`/`nclc`) `transfer_characteristics` to accurately distinguish
///    PQ (16), HLG (18), and SDR (1/6/13/14/15) for `#EXT-X-STREAM-INF:VIDEO-RANGE=...`.
public enum MP4InitPatcher {
    private static let fourCCMoov: UInt32 = 0x6D6F_6F76 // "moov"
    private static let fourCCTrak: UInt32 = 0x7472_616B // "trak"
    private static let fourCCMdia: UInt32 = 0x6D64_6961 // "mdia"
    private static let fourCCMinf: UInt32 = 0x6D69_6E66 // "minf"
    private static let fourCCStbl: UInt32 = 0x7374_626C // "stbl"
    private static let fourCCStsd: UInt32 = 0x7374_7364 // "stsd"
    private static let fourCCHev1: UInt32 = 0x6865_7631 // "hev1"
    private static let fourCCHvc1: UInt32 = 0x6876_6331 // "hvc1"
    private static let fourCCDvhe: UInt32 = 0x6476_6865 // "dvhe"
    private static let fourCCDvh1: UInt32 = 0x6476_6831 // "dvh1"
    private static let fourCCAv01: UInt32 = 0x6176_3031 // "av01"
    private static let fourCCAvc1: UInt32 = 0x6176_6331 // "avc1"
    private static let fourCCAvc3: UInt32 = 0x6176_6333 // "avc3"
    private static let fourCCHvcC: UInt32 = 0x6876_6343 // "hvcC"
    private static let fourCCColr: UInt32 = 0x636F_6C72 // "colr"
    private static let fourCCNclx: UInt32 = 0x6E63_6C78 // "nclx"
    private static let fourCCNclc: UInt32 = 0x6E63_6C63 // "nclc"

    /// ISO/IEC 14496-12 `VisualSampleEntry` fixed payload size after the 8-byte box header.
    private static let visualSampleEntryFixedPayloadSize = 78

    /// Normalizes RFC 6381 codec strings for Apple HLS `master.m3u8` `CODECS` attribute.
    /// Apple's HLS parser rejects `hev1.*` and `dvhe.*` in favor of `hvc1.*` and `dvh1.*`.
    public static func normalizeHLSCodecString(_ codec: String) -> String {
        let trimmed = codec.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if lower.hasPrefix("hev1.") {
            return "hvc1." + String(trimmed.dropFirst(5))
        }
        if lower == "hev1" {
            return "hvc1"
        }
        if lower.hasPrefix("dvhe.") {
            return "dvh1." + String(trimmed.dropFirst(5))
        }
        if lower == "dvhe" {
            return "dvh1"
        }
        return trimmed
    }

    public static func inspectAndPatchVideoInit(_ data: Data) -> MP4InitInspectionResult {
        guard data.count >= 16 else {
            return MP4InitInspectionResult(
                patchedData: data,
                didRewriteHEVCTag: false,
                detectedVideoRange: nil
            )
        }

        var bytes = Array(data)
        var didRewrite = false
        var detectedRange: MP4VideoRange?

        scanContainer(
            bytes: &bytes,
            range: 0..<bytes.count,
            targetPath: [fourCCMoov, fourCCTrak, fourCCMdia, fourCCMinf, fourCCStbl, fourCCStsd],
            depth: 0,
            didRewrite: &didRewrite,
            detectedRange: &detectedRange
        )

        let outputData = didRewrite ? Data(bytes) : data
        return MP4InitInspectionResult(
            patchedData: outputData,
            didRewriteHEVCTag: didRewrite,
            detectedVideoRange: detectedRange
        )
    }

    private struct BoxBounds {
        let typeOffset: Int
        let payloadStart: Int
        let boxEnd: Int
        let boxType: UInt32
    }

    private static func readBox(in bytes: [UInt8], at offset: Int, limit: Int) -> BoxBounds? {
        guard offset >= 0, offset + 8 <= limit else { return nil }
        let size32 = readUInt32(bytes, at: offset)
        let boxType = readUInt32(bytes, at: offset + 4)

        let headerSize: Int
        let boxSize: Int
        if size32 == 1 {
            guard offset + 16 <= limit else { return nil }
            let size64 = readUInt64(bytes, at: offset + 8)
            guard size64 >= 16, size64 <= UInt64(limit - offset) else { return nil }
            headerSize = 16
            boxSize = Int(size64)
        } else if size32 == 0 {
            headerSize = 8
            boxSize = limit - offset
        } else {
            guard size32 >= 8, Int(size32) <= limit - offset else { return nil }
            headerSize = 8
            boxSize = Int(size32)
        }

        return BoxBounds(
            typeOffset: offset + 4,
            payloadStart: offset + headerSize,
            boxEnd: offset + boxSize,
            boxType: boxType
        )
    }

    private static func scanContainer(
        bytes: inout [UInt8],
        range: Range<Int>,
        targetPath: [UInt32],
        depth: Int,
        didRewrite: inout Bool,
        detectedRange: inout MP4VideoRange?
    ) {
        guard depth < targetPath.count else { return }
        let expectedType = targetPath[depth]
        var cursor = range.lowerBound

        while cursor + 8 <= range.upperBound {
            guard let box = readBox(in: bytes, at: cursor, limit: range.upperBound) else {
                break
            }
            if box.boxType == expectedType {
                if depth == targetPath.count - 1 {
                    inspectAndPatchStsd(
                        bytes: &bytes,
                        payloadStart: box.payloadStart,
                        boxEnd: box.boxEnd,
                        didRewrite: &didRewrite,
                        detectedRange: &detectedRange
                    )
                } else {
                    scanContainer(
                        bytes: &bytes,
                        range: box.payloadStart..<box.boxEnd,
                        targetPath: targetPath,
                        depth: depth + 1,
                        didRewrite: &didRewrite,
                        detectedRange: &detectedRange
                    )
                }
            }
            guard box.boxEnd > cursor else { break }
            cursor = box.boxEnd
        }
    }

    private static func inspectAndPatchStsd(
        bytes: inout [UInt8],
        payloadStart: Int,
        boxEnd: Int,
        didRewrite: inout Bool,
        detectedRange: inout MP4VideoRange?
    ) {
        // stsd FullBox payload: version(1) + flags(3) + entry_count(4) = 8 bytes
        guard payloadStart + 8 <= boxEnd else { return }
        let entryCount = Int(readUInt32(bytes, at: payloadStart + 4))
        var cursor = payloadStart + 8

        for _ in 0..<min(entryCount, 16) {
            guard let entry = readBox(in: bytes, at: cursor, limit: boxEnd) else {
                break
            }

            let isVisualEntry = entry.boxType == fourCCHev1
                || entry.boxType == fourCCHvc1
                || entry.boxType == fourCCDvhe
                || entry.boxType == fourCCDvh1
                || entry.boxType == fourCCAv01
                || entry.boxType == fourCCAvc1
                || entry.boxType == fourCCAvc3

            if isVisualEntry {
                let childrenStart = entry.payloadStart + visualSampleEntryFixedPayloadSize
                if childrenStart < entry.boxEnd {
                    var hasHVCC = false
                    var childCursor = childrenStart

                    while childCursor + 8 <= entry.boxEnd {
                        guard let child = readBox(in: bytes, at: childCursor, limit: entry.boxEnd) else {
                            break
                        }
                        if child.boxType == fourCCHvcC {
                            hasHVCC = true
                        } else if child.boxType == fourCCColr {
                            if let range = parseColrBox(
                                bytes: bytes,
                                payloadStart: child.payloadStart,
                                boxEnd: child.boxEnd
                            ) {
                                detectedRange = range
                            }
                        }
                        guard child.boxEnd > childCursor else { break }
                        childCursor = child.boxEnd
                    }

                    if hasHVCC {
                        if entry.boxType == fourCCHev1 {
                            writeUInt32(fourCCHvc1, to: &bytes, at: entry.typeOffset)
                            didRewrite = true
                        } else if entry.boxType == fourCCDvhe {
                            writeUInt32(fourCCDvh1, to: &bytes, at: entry.typeOffset)
                            didRewrite = true
                        }
                    }
                }
            }

            guard entry.boxEnd > cursor else { break }
            cursor = entry.boxEnd
        }
    }

    private static func parseColrBox(
        bytes: [UInt8],
        payloadStart: Int,
        boxEnd: Int
    ) -> MP4VideoRange? {
        // colour_type(4) + colour_primaries(2) + transfer_characteristics(2) + matrix_coefficients(2)
        guard payloadStart + 10 <= boxEnd else { return nil }
        let colourType = readUInt32(bytes, at: payloadStart)
        guard colourType == fourCCNclx || colourType == fourCCNclc else {
            return nil
        }

        let transferCharacteristics = readUInt16(bytes, at: payloadStart + 6)
        switch transferCharacteristics {
        case 16:
            // SMPTE ST 2084 (Perceptual Quantizer / HDR10 / Dolby Vision)
            return .pq
        case 18:
            // ARIB STD-B67 (Hybrid Log-Gamma / HLG — common on Bilibili HDR 真彩 qn=125)
            return .hlg
        case 1, 6, 13, 14, 15:
            // BT.709 / BT.601 / sRGB / BT.2020 SDR
            return .sdr
        default:
            return nil
        }
    }

    private static func readUInt16(_ bytes: [UInt8], at index: Int) -> UInt16 {
        (UInt16(bytes[index]) << 8) | UInt16(bytes[index + 1])
    }

    private static func readUInt32(_ bytes: [UInt8], at index: Int) -> UInt32 {
        (UInt32(bytes[index]) << 24)
            | (UInt32(bytes[index + 1]) << 16)
            | (UInt32(bytes[index + 2]) << 8)
            | UInt32(bytes[index + 3])
    }

    private static func readUInt64(_ bytes: [UInt8], at index: Int) -> UInt64 {
        var value: UInt64 = 0
        for i in 0..<8 {
            value = (value << 8) | UInt64(bytes[index + i])
        }
        return value
    }

    private static func writeUInt32(_ value: UInt32, to bytes: inout [UInt8], at index: Int) {
        bytes[index] = UInt8((value >> 24) & 0xFF)
        bytes[index + 1] = UInt8((value >> 16) & 0xFF)
        bytes[index + 2] = UInt8((value >> 8) & 0xFF)
        bytes[index + 3] = UInt8(value & 0xFF)
    }
}

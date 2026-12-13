import Foundation

public enum SegmentIndexError: Error, Sendable, Equatable {
    case malformed
}

public struct ByteSpan: Sendable, Equatable {
    public let lower: Int64
    public let upper: Int64

    public var count: Int64 {
        upper - lower + 1
    }

    public var rangeHeaderValue: String {
        "bytes=\(lower)-\(upper)"
    }

    public init(lower: Int64, upper: Int64) throws {
        guard lower >= 0, upper >= lower else {
            throw SegmentIndexError.malformed
        }
        let (_, countOverflow) = (upper - lower).addingReportingOverflow(1)
        guard !countOverflow else {
            throw SegmentIndexError.malformed
        }
        self.lower = lower
        self.upper = upper
    }

    public init(parsing rangeString: String) throws {
        let trimmed = rangeString.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2,
              let low = Int64(parts[0]),
              let high = Int64(parts[1]) else {
            throw SegmentIndexError.malformed
        }
        try self.init(lower: low, upper: high)
    }
}

public struct IndexedSegment: Sendable, Equatable {
    public let bytes: ByteSpan
    public let seconds: Double

    public init(bytes: ByteSpan, seconds: Double) {
        self.bytes = bytes
        self.seconds = seconds
    }
}

public enum SegmentIndexParser {
    private static let sidxBoxType: UInt32 = 0x7369_6478 // "sidx"

    public static func parse(
        _ data: Data,
        beginning: Int64
    ) throws -> (start: Double, segments: [IndexedSegment]) {
        guard beginning >= 0, data.count >= 8 else {
            throw SegmentIndexError.malformed
        }

        let bytes = Array(data)
        let totalCount = bytes.count
        var boxStart = 0

        while boxStart + 8 <= totalCount {
            let size32 = try readUInt32(bytes, at: boxStart)
            let boxType = try readUInt32(bytes, at: boxStart + 4)

            let headerSize: Int
            let boxSize: Int

            if size32 == 1 {
                guard boxStart + 16 <= totalCount else {
                    throw SegmentIndexError.malformed
                }
                let size64 = try readUInt64(bytes, at: boxStart + 8)
                guard size64 >= 16, size64 <= UInt64(totalCount - boxStart) else {
                    throw SegmentIndexError.malformed
                }
                headerSize = 16
                boxSize = Int(size64)
            } else if size32 == 0 {
                headerSize = 8
                boxSize = totalCount - boxStart
            } else {
                guard size32 >= 8, Int(size32) <= totalCount - boxStart else {
                    throw SegmentIndexError.malformed
                }
                headerSize = 8
                boxSize = Int(size32)
            }

            let boxEnd = boxStart + boxSize
            if boxType == sidxBoxType {
                return try parseSidxBox(
                    bytes: bytes,
                    payloadStart: boxStart + headerSize,
                    boxEnd: boxEnd,
                    beginning: beginning
                )
            }

            boxStart = boxEnd
        }

        throw SegmentIndexError.malformed
    }

    private static func parseSidxBox(
        bytes: [UInt8],
        payloadStart: Int,
        boxEnd: Int,
        beginning: Int64
    ) throws -> (start: Double, segments: [IndexedSegment]) {
        // FullBox (4) + reference_ID (4) + timescale (4) = minimum 12 bytes
        guard payloadStart + 12 <= boxEnd else {
            throw SegmentIndexError.malformed
        }

        let version = bytes[payloadStart]
        guard version == 0 || version == 1 else {
            throw SegmentIndexError.malformed
        }

        let timescale = try readUInt32(bytes, at: payloadStart + 8)
        guard timescale > 0 else {
            throw SegmentIndexError.malformed
        }

        var cursorOffset = payloadStart + 12
        let earliestPresentationTime: UInt64
        let firstOffset: UInt64

        if version == 0 {
            guard cursorOffset + 8 <= boxEnd else {
                throw SegmentIndexError.malformed
            }
            earliestPresentationTime = UInt64(try readUInt32(bytes, at: cursorOffset))
            firstOffset = UInt64(try readUInt32(bytes, at: cursorOffset + 4))
            cursorOffset += 8
        } else {
            guard cursorOffset + 16 <= boxEnd else {
                throw SegmentIndexError.malformed
            }
            earliestPresentationTime = try readUInt64(bytes, at: cursorOffset)
            firstOffset = try readUInt64(bytes, at: cursorOffset + 8)
            cursorOffset += 16
        }

        // reserved (2) + reference_count (2)
        guard cursorOffset + 4 <= boxEnd else {
            throw SegmentIndexError.malformed
        }
        let referenceCount = Int(try readUInt16(bytes, at: cursorOffset + 2))
        cursorOffset += 4

        guard referenceCount > 0 else {
            throw SegmentIndexError.malformed
        }

        let (entriesBytes, mulOverflow) = referenceCount.multipliedReportingOverflow(by: 12)
        guard !mulOverflow, cursorOffset + entriesBytes <= boxEnd else {
            throw SegmentIndexError.malformed
        }

        guard firstOffset <= UInt64(Int64.max) else {
            throw SegmentIndexError.malformed
        }
        let (basePlusBoxEnd, ov1) = beginning.addingReportingOverflow(Int64(boxEnd))
        guard !ov1 else { throw SegmentIndexError.malformed }
        var byteCursor: Int64
        let ov2: Bool
        (byteCursor, ov2) = basePlusBoxEnd.addingReportingOverflow(Int64(firstOffset))
        guard !ov2, byteCursor >= 0 else { throw SegmentIndexError.malformed }

        let startSeconds = Double(earliestPresentationTime) / Double(timescale)
        var segments: [IndexedSegment] = []
        segments.reserveCapacity(referenceCount)

        for _ in 0..<referenceCount {
            let word0 = try readUInt32(bytes, at: cursorOffset)
            let subsegmentDuration = try readUInt32(bytes, at: cursorOffset + 4)
            // word2 (SAP flags) occupies bytes [cursorOffset + 8 ..< cursorOffset + 12]
            cursorOffset += 12

            let referencedSize = Int64(word0 & 0x7FFF_FFFF)
            guard referencedSize > 0, subsegmentDuration > 0 else {
                throw SegmentIndexError.malformed
            }

            let (nextCursor, ov3) = byteCursor.addingReportingOverflow(referencedSize)
            guard !ov3 else {
                throw SegmentIndexError.malformed
            }

            let span = try ByteSpan(lower: byteCursor, upper: nextCursor - 1)
            let seconds = Double(subsegmentDuration) / Double(timescale)
            segments.append(IndexedSegment(bytes: span, seconds: seconds))
            byteCursor = nextCursor
        }

        return (start: startSeconds, segments: segments)
    }

    private static func readUInt16(_ bytes: [UInt8], at index: Int) throws -> UInt16 {
        guard index >= 0, index + 2 <= bytes.count else {
            throw SegmentIndexError.malformed
        }
        return (UInt16(bytes[index]) << 8) | UInt16(bytes[index + 1])
    }

    private static func readUInt32(_ bytes: [UInt8], at index: Int) throws -> UInt32 {
        guard index >= 0, index + 4 <= bytes.count else {
            throw SegmentIndexError.malformed
        }
        return (UInt32(bytes[index]) << 24)
            | (UInt32(bytes[index + 1]) << 16)
            | (UInt32(bytes[index + 2]) << 8)
            | UInt32(bytes[index + 3])
    }

    private static func readUInt64(_ bytes: [UInt8], at index: Int) throws -> UInt64 {
        guard index >= 0, index + 8 <= bytes.count else {
            throw SegmentIndexError.malformed
        }
        var value: UInt64 = 0
        for i in 0..<8 {
            value = (value << 8) | UInt64(bytes[index + i])
        }
        return value
    }
}

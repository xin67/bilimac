import Foundation
import Testing
import BiliMedia

private func appendBE16(_ data: inout Data, _ value: UInt16) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

private func appendBE32(_ data: inout Data, _ value: UInt32) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

private func appendBE64(_ data: inout Data, _ value: UInt64) {
    var be = value.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

func makeSidxBox(
    version: UInt8,
    timescale: UInt32,
    earliestPresentationTime: UInt64,
    firstOffset: UInt64,
    entries: [(size: UInt32, duration: UInt32)]
) -> Data {
    var payload = Data()
    payload.append(version)
    payload.append(contentsOf: [0, 0, 0]) // flags
    appendBE32(&payload, 1) // reference_ID
    appendBE32(&payload, timescale)

    if version == 0 {
        appendBE32(&payload, UInt32(earliestPresentationTime))
        appendBE32(&payload, UInt32(firstOffset))
    } else {
        appendBE64(&payload, earliestPresentationTime)
        appendBE64(&payload, firstOffset)
    }

    appendBE16(&payload, 0) // reserved
    appendBE16(&payload, UInt16(entries.count))

    for entry in entries {
        appendBE32(&payload, entry.size & 0x7FFF_FFFF)
        appendBE32(&payload, entry.duration)
        appendBE32(&payload, 0x9000_0000) // starts_with_SAP = 1, SAP_type = 1
    }

    var box = Data()
    appendBE32(&box, UInt32(8 + payload.count))
    appendBE32(&box, 0x7369_6478) // "sidx"
    box.append(payload)
    return box
}

@Test("SegmentIndexParser parses ISO BMFF sidx version 0 accurately")
func segmentIndexParserVersion0() throws {
    // Prefix with a 12-byte 'free' box to verify box traversal
    var data = Data()
    appendBE32(&data, 12)
    appendBE32(&data, 0x6672_6565) // "free"
    data.append(contentsOf: [0, 0, 0, 0])

    let sidx = makeSidxBox(
        version: 0,
        timescale: 1000,
        earliestPresentationTime: 500,
        firstOffset: 16,
        entries: [
            (size: 1000, duration: 2500),
            (size: 2048, duration: 4000),
        ]
    )
    data.append(sidx)

    let beginning: Int64 = 1000
    let boxEnd = Int64(data.count) // 12 + sidx.count
    let expectedFirstStart = beginning + boxEnd + 16

    let parsed = try SegmentIndexParser.parse(data, beginning: beginning)
    #expect(parsed.start == 0.5)
    #expect(parsed.segments.count == 2)

    #expect(parsed.segments[0].bytes == (try ByteSpan(lower: expectedFirstStart, upper: expectedFirstStart + 999)))
    #expect(parsed.segments[0].seconds == 2.5)

    #expect(parsed.segments[1].bytes == (try ByteSpan(lower: expectedFirstStart + 1000, upper: expectedFirstStart + 1000 + 2047)))
    #expect(parsed.segments[1].seconds == 4.0)
}

@Test("SegmentIndexParser parses ISO BMFF sidx version 1 (64-bit time and offset)")
func segmentIndexParserVersion1() throws {
    let sidx = makeSidxBox(
        version: 1,
        timescale: 90_000,
        earliestPresentationTime: 180_000,
        firstOffset: 64,
        entries: [
            (size: 4096, duration: 270_000),
            (size: 8192, duration: 450_000),
        ]
    )

    let beginning: Int64 = 512
    let expectedFirstStart = beginning + Int64(sidx.count) + 64

    let parsed = try SegmentIndexParser.parse(sidx, beginning: beginning)
    #expect(parsed.start == 2.0)
    #expect(parsed.segments.count == 2)
    #expect(parsed.segments[0].bytes == (try ByteSpan(lower: expectedFirstStart, upper: expectedFirstStart + 4095)))
    #expect(parsed.segments[0].seconds == 3.0)
    #expect(parsed.segments[1].bytes == (try ByteSpan(lower: expectedFirstStart + 4096, upper: expectedFirstStart + 4096 + 8191)))
    #expect(parsed.segments[1].seconds == 5.0)
}

@Test("SegmentIndexParser and ByteSpan reject malformed inputs")
func segmentIndexParserRejectsMalformedData() {
    #expect(throws: SegmentIndexError.malformed) {
        _ = try ByteSpan(parsing: "invalid")
    }
    #expect(throws: SegmentIndexError.malformed) {
        _ = try ByteSpan(parsing: "200-100")
    }
    #expect(throws: SegmentIndexError.malformed) {
        _ = try SegmentIndexParser.parse(Data([0, 1, 2]), beginning: 0)
    }

    // Wrong version = 2
    let badVersion = makeSidxBox(
        version: 2,
        timescale: 1000,
        earliestPresentationTime: 0,
        firstOffset: 0,
        entries: [(size: 100, duration: 1000)]
    )
    #expect(throws: SegmentIndexError.malformed) {
        _ = try SegmentIndexParser.parse(badVersion, beginning: 0)
    }

    // Zero timescale
    let zeroTimescale = makeSidxBox(
        version: 0,
        timescale: 0,
        earliestPresentationTime: 0,
        firstOffset: 0,
        entries: [(size: 100, duration: 1000)]
    )
    #expect(throws: SegmentIndexError.malformed) {
        _ = try SegmentIndexParser.parse(zeroTimescale, beginning: 0)
    }

    // Truncated sidx
    let valid = makeSidxBox(
        version: 0,
        timescale: 1000,
        earliestPresentationTime: 0,
        firstOffset: 0,
        entries: [(size: 100, duration: 1000)]
    )
    #expect(throws: SegmentIndexError.malformed) {
        _ = try SegmentIndexParser.parse(Data(valid.dropLast(4)), beginning: 0)
    }
}

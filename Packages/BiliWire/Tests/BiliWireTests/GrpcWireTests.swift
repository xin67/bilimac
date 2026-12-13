import Foundation
import Testing
import BiliWire

@Test("GrpcFrameCodec round-trips short payload without compression (flag == 0)")
func grpcFrameCodecShortPayload() throws {
    let payload = Data("hello-bilibili".utf8)
    let frame = try GrpcFrameCodec.encode(payload, compressThreshold: 64)

    #expect(frame.count == 5 + payload.count)
    #expect(frame[0] == 0)

    let decoded = try GrpcFrameCodec.decode(frame)
    #expect(decoded == payload)
}

@Test("GrpcFrameCodec round-trips long payload with GZip compression (flag == 1)")
func grpcFrameCodecLongPayloadGZip() throws {
    let repeated = String(repeating: "BiliMac gRPC payload verification block! ", count: 20)
    let payload = Data(repeated.utf8)
    #expect(payload.count > 64)

    let frame = try GrpcFrameCodec.encode(payload, compressThreshold: 64)
    #expect(frame[0] == 1)
    #expect(frame.count < payload.count)

    let decoded = try GrpcFrameCodec.decode(frame)
    #expect(decoded == payload)
}

@Test("GrpcFrameCodec rejects invalid compression flag and truncated frames")
func grpcFrameCodecErrorCases() {
    #expect(throws: BiliWireError.frameTooShort(3)) {
        _ = try GrpcFrameCodec.decode(Data([0, 0, 0]))
    }

    #expect(throws: BiliWireError.frameTruncated(expected: 15, actual: 7)) {
        _ = try GrpcFrameCodec.decode(Data([0, 0, 0, 0, 10, 1, 2]))
    }

    #expect(throws: BiliWireError.invalidCompressionFlag(2)) {
        _ = try GrpcFrameCodec.decode(Data([2, 0, 0, 0, 1, 0xFF]))
    }
}

@Test("ProtoWriter and ProtoReader round-trip varint, int64, string, bytes, fixed, and nested messages")
func protoWriterReaderRoundTrip() throws {
    var writer = ProtoWriter()
    writer.varint(field: 1, value: 42)
    writer.int64(field: 2, value: -352)
    writer.string(field: 3, value: "BiliMac 桌面端")
    writer.bytes(field: 4, value: Data([0xDE, 0xAD, 0xBE, 0xEF]))
    writer.fixed32(field: 5, value: 0x1234_5678)
    writer.fixed64(field: 6, value: 0x0123_4567_89AB_CDEF)
    writer.message(field: 7) { nested in
        nested.int32(field: 1, value: 2_001_100)
        nested.string(field: 2, value: "android_hd")
    }
    // Unknown field to verify callers can skip gracefully
    writer.string(field: 99, value: "ignored-unknown")

    var reader = ProtoReader(data: writer.data)
    var gotVarint: UInt64?
    var gotInt64: Int64?
    var gotString: String?
    var gotBytes: Data?
    var gotFixed32: UInt32?
    var gotFixed64: UInt64?
    var nestedBuild: Int32?
    var nestedMobiApp: String?

    try reader.forEachField { field in
        switch field.fieldNumber {
        case 1:
            gotVarint = field.varintValue
        case 2:
            gotInt64 = field.int64Value
        case 3:
            gotString = field.stringValue
        case 4:
            gotBytes = field.bytesValue
        case 5:
            gotFixed32 = field.fixed32Value
        case 6:
            gotFixed64 = field.fixed64Value
        case 7:
            if let nestedData = field.bytesValue {
                var sub = ProtoReader(data: nestedData)
                try sub.forEachField { subField in
                    if subField.fieldNumber == 1 { nestedBuild = subField.int32Value }
                    if subField.fieldNumber == 2 { nestedMobiApp = subField.stringValue }
                }
            }
        default:
            break
        }
    }

    #expect(gotVarint == 42)
    #expect(gotInt64 == -352)
    #expect(gotString == "BiliMac 桌面端")
    #expect(gotBytes == Data([0xDE, 0xAD, 0xBE, 0xEF]))
    #expect(gotFixed32 == 0x1234_5678)
    #expect(gotFixed64 == 0x0123_4567_89AB_CDEF)
    #expect(nestedBuild == 2_001_100)
    #expect(nestedMobiApp == "android_hd")
}

@Test("BiliGrpcMetadata generates valid non-empty Base64 headers with expected protobuf fields")
func biliGrpcMetadataHeaders() throws {
    let metadata = BiliGrpcMetadata(
        accessKey: "acc_token_001",
        buvid: "XY1234567890",
        sessionId: "a1b2c3d4"
    )
    let headers = metadata.makeHeaders()
    let expectedKeys = [
        "x-bili-network-bin",
        "x-bili-locale-bin",
        "x-bili-fawkes-req-bin",
        "x-bili-device-bin",
        "x-bili-metadata-bin",
    ]

    for key in expectedKeys {
        let value = headers[key] ?? ""
        #expect(!value.isEmpty)
        let decoded = try #require(Data(base64Encoded: value))
        #expect(!decoded.isEmpty)
    }

    // Verify metadata-bin decodes expected access_key and build
    let metaData = try #require(Data(base64Encoded: headers["x-bili-metadata-bin"] ?? ""))
    var reader = ProtoReader(data: metaData)
    let fields = try reader.readAllFields()
    #expect(fields.first(where: { $0.fieldNumber == 1 })?.stringValue == "acc_token_001")
    #expect(fields.first(where: { $0.fieldNumber == 2 })?.stringValue == "android_hd")
    #expect(fields.first(where: { $0.fieldNumber == 4 })?.int32Value == 2_001_100)
    #expect(fields.first(where: { $0.fieldNumber == 6 })?.stringValue == "XY1234567890")
}

@Test("BiliGrpcStatus decodes unpadded Base64 Grpc-Status-Details-Bin including nested Bilibili detail")
func biliGrpcStatusDecoding() throws {
    var inner = ProtoWriter()
    inner.int32(field: 1, value: -400)
    inner.string(field: 2, value: "请求参数错误")

    var statusWriter = ProtoWriter()
    statusWriter.int32(field: 1, value: 3)
    statusWriter.string(field: 2, value: "invalid argument")
    statusWriter.message(field: 3) { anyDetail in
        anyDetail.string(field: 1, value: "type.googleapis.com/bilibili.rpc.Status")
        anyDetail.bytes(field: 2, value: inner.data)
    }

    // Strip '=' padding to test auto-padding support
    let unpaddedBase64 = statusWriter.data.base64EncodedString().replacingOccurrences(of: "=", with: "")
    let decoded = try BiliGrpcStatus.decode(base64: unpaddedBase64)

    #expect(decoded.code == 3)
    #expect(decoded.message == "invalid argument")
    #expect(decoded.details.count == 1)
    #expect(decoded.details[0].typeURL == "type.googleapis.com/bilibili.rpc.Status")
    #expect(decoded.details[0].nestedCode == -400)
    #expect(decoded.details[0].nestedMessage == "请求参数错误")
    #expect(decoded.effectiveCode == -400)
    #expect(decoded.effectiveMessage == "请求参数错误")
}

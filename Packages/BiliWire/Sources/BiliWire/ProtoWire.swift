import Foundation

public struct ProtoWriter: Sendable {
    public private(set) var data: Data

    public init() {
        self.data = Data()
    }

    public mutating func varint(field: Int, value: UInt64) {
        writeTag(field: field, wireType: 0)
        writeRawVarint(value)
    }

    public mutating func int64(field: Int, value: Int64) {
        varint(field: field, value: UInt64(bitPattern: value))
    }

    public mutating func int32(field: Int, value: Int32) {
        int64(field: field, value: Int64(value))
    }

    public mutating func bool(field: Int, value: Bool) {
        varint(field: field, value: value ? 1 : 0)
    }

    public mutating func string(field: Int, value: String) {
        bytes(field: field, value: Data(value.utf8))
    }

    public mutating func bytes(field: Int, value: Data) {
        writeTag(field: field, wireType: 2)
        writeRawVarint(UInt64(value.count))
        data.append(value)
    }

    public mutating func message(field: Int, body: (inout ProtoWriter) -> Void) {
        var nested = ProtoWriter()
        body(&nested)
        bytes(field: field, value: nested.data)
    }

    public mutating func fixed32(field: Int, value: UInt32) {
        writeTag(field: field, wireType: 5)
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    public mutating func fixed64(field: Int, value: UInt64) {
        writeTag(field: field, wireType: 1)
        var le = value.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private mutating func writeTag(field: Int, wireType: UInt8) {
        let tag = (UInt64(field) << 3) | UInt64(wireType & 0x07)
        writeRawVarint(tag)
    }

    private mutating func writeRawVarint(_ value: UInt64) {
        var v = value
        while v >= 0x80 {
            data.append(UInt8((v & 0x7F) | 0x80))
            v >>= 7
        }
        data.append(UInt8(v))
    }
}

public enum ProtoWireValue: Sendable, Equatable {
    case varint(UInt64)
    case fixed64(UInt64)
    case lengthDelimited(Data)
    case fixed32(UInt32)
}

public struct ProtoField: Sendable, Equatable {
    public let fieldNumber: Int
    public let value: ProtoWireValue

    public init(fieldNumber: Int, value: ProtoWireValue) {
        self.fieldNumber = fieldNumber
        self.value = value
    }

    public var varintValue: UInt64? {
        if case let .varint(v) = value { return v }
        return nil
    }

    public var int64Value: Int64? {
        varintValue.map(Int64.init(bitPattern:))
    }

    public var int32Value: Int32? {
        int64Value.map { Int32(truncatingIfNeeded: $0) }
    }

    public var bytesValue: Data? {
        if case let .lengthDelimited(d) = value { return d }
        return nil
    }

    public var stringValue: String? {
        bytesValue.flatMap { String(data: $0, encoding: .utf8) }
    }

    public var fixed32Value: UInt32? {
        if case let .fixed32(v) = value { return v }
        return nil
    }

    public var fixed64Value: UInt64? {
        if case let .fixed64(v) = value { return v }
        return nil
    }
}

public struct ProtoReader: Sendable {
    private let bytes: [UInt8]
    private var offset: Int = 0

    public init(data: Data) {
        self.bytes = Array(data)
    }

    public var hasMore: Bool {
        offset < bytes.count
    }

    public mutating func nextField() throws -> ProtoField? {
        guard hasMore else { return nil }

        let tag = try readRawVarint()
        let fieldNumber = Int(tag >> 3)
        let wireType = UInt8(tag & 0x07)

        guard fieldNumber > 0 else {
            throw BiliWireError.malformedProtobuf("Invalid field number 0")
        }

        switch wireType {
        case 0:
            let v = try readRawVarint()
            return ProtoField(fieldNumber: fieldNumber, value: .varint(v))

        case 1:
            guard offset + 8 <= bytes.count else {
                throw BiliWireError.malformedProtobuf("Truncated fixed64 field \(fieldNumber)")
            }
            var v: UInt64 = 0
            for i in 0..<8 {
                v |= UInt64(bytes[offset + i]) << (i * 8)
            }
            offset += 8
            return ProtoField(fieldNumber: fieldNumber, value: .fixed64(v))

        case 2:
            let length = try readRawVarint()
            guard length <= UInt64(bytes.count - offset) else {
                throw BiliWireError.malformedProtobuf("Truncated length-delimited field \(fieldNumber)")
            }
            let intLen = Int(length)
            let slice = Data(bytes[offset..<(offset + intLen)])
            offset += intLen
            return ProtoField(fieldNumber: fieldNumber, value: .lengthDelimited(slice))

        case 5:
            guard offset + 4 <= bytes.count else {
                throw BiliWireError.malformedProtobuf("Truncated fixed32 field \(fieldNumber)")
            }
            var v: UInt32 = 0
            for i in 0..<4 {
                v |= UInt32(bytes[offset + i]) << (i * 8)
            }
            offset += 4
            return ProtoField(fieldNumber: fieldNumber, value: .fixed32(v))

        default:
            throw BiliWireError.invalidProtobufWireType(wireType)
        }
    }

    public mutating func readAllFields() throws -> [ProtoField] {
        var fields: [ProtoField] = []
        while let field = try nextField() {
            fields.append(field)
        }
        return fields
    }

    public mutating func forEachField(_ body: (ProtoField) throws -> Void) throws {
        while let field = try nextField() {
            try body(field)
        }
    }

    private mutating func readRawVarint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while offset < bytes.count {
            let byte = bytes[offset]
            offset += 1
            if shift >= 64 {
                throw BiliWireError.malformedProtobuf("Varint overflow")
            }
            result |= UInt64(byte & 0x7F) << shift
            if (byte & 0x80) == 0 {
                return result
            }
            shift += 7
        }
        throw BiliWireError.malformedProtobuf("Unexpected EOF while reading varint")
    }
}

public struct BiliGrpcStatusDetail: Sendable, Equatable {
    public let typeURL: String
    public let rawValue: Data
    public let nestedCode: Int32?
    public let nestedMessage: String?

    public init(
        typeURL: String,
        rawValue: Data,
        nestedCode: Int32? = nil,
        nestedMessage: String? = nil
    ) {
        self.typeURL = typeURL
        self.rawValue = rawValue
        self.nestedCode = nestedCode
        self.nestedMessage = nestedMessage
    }
}

public struct BiliGrpcStatus: Sendable, Equatable {
    public let code: Int32
    public let message: String
    public let details: [BiliGrpcStatusDetail]

    public init(code: Int32, message: String, details: [BiliGrpcStatusDetail] = []) {
        self.code = code
        self.message = message
        self.details = details
    }

    public var effectiveCode: Int {
        if let nested = details.compactMap(\.nestedCode).first(where: { $0 != 0 }) {
            return Int(nested)
        }
        return Int(code)
    }

    public var effectiveMessage: String {
        if let nested = details.compactMap(\.nestedMessage).first(where: { !$0.isEmpty }) {
            return nested
        }
        return message
    }

    public static func decode(base64: String) throws -> BiliGrpcStatus {
        var normalized = base64
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")

        let remainder = normalized.count % 4
        if remainder != 0 {
            normalized.append(String(repeating: "=", count: 4 - remainder))
        }

        guard let data = Data(base64Encoded: normalized) else {
            throw BiliWireError.invalidBase64
        }
        return try decode(data: data)
    }

    public static func decode(data: Data) throws -> BiliGrpcStatus {
        var reader = ProtoReader(data: data)
        var code: Int32 = 0
        var message = ""
        var details: [BiliGrpcStatusDetail] = []

        try reader.forEachField { field in
            switch field.fieldNumber {
            case 1:
                code = field.int32Value ?? code
            case 2:
                message = field.stringValue ?? message
            case 3:
                if let detailData = field.bytesValue {
                    details.append(try decodeAnyDetail(detailData))
                }
            default:
                break
            }
        }

        return BiliGrpcStatus(code: code, message: message, details: details)
    }

    private static func decodeAnyDetail(_ data: Data) throws -> BiliGrpcStatusDetail {
        var reader = ProtoReader(data: data)
        var typeURL = ""
        var rawValue = Data()

        try reader.forEachField { field in
            switch field.fieldNumber {
            case 1:
                typeURL = field.stringValue ?? typeURL
            case 2:
                rawValue = field.bytesValue ?? rawValue
            default:
                break
            }
        }

        var nestedCode: Int32?
        var nestedMessage: String?
        if !rawValue.isEmpty {
            var nestedReader = ProtoReader(data: rawValue)
            if let fields = try? nestedReader.readAllFields() {
                for field in fields {
                    if field.fieldNumber == 1, let v = field.int32Value {
                        nestedCode = v
                    } else if field.fieldNumber == 2, let m = field.stringValue {
                        nestedMessage = m
                    }
                }
            }
        }

        return BiliGrpcStatusDetail(
            typeURL: typeURL,
            rawValue: rawValue,
            nestedCode: nestedCode,
            nestedMessage: nestedMessage
        )
    }
}

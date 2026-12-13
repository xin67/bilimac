import Foundation
import zlib

public enum BiliWireError: Error, Sendable, Equatable {
    case frameTooShort(Int)
    case frameTruncated(expected: Int, actual: Int)
    case invalidCompressionFlag(UInt8)
    case compressionFailed(Int32)
    case decompressionFailed(Int32)
    case invalidProtobufWireType(UInt8)
    case malformedProtobuf(String)
    case invalidBase64
}

public enum GrpcFrameCodec {
    public static func encode(_ payload: Data, compressThreshold: Int = 64) throws -> Data {
        let shouldCompress = payload.count > compressThreshold
        let flag: UInt8 = shouldCompress ? 1 : 0
        let body: Data = shouldCompress ? try gzip(payload) : payload

        var frame = Data()
        frame.reserveCapacity(5 + body.count)
        frame.append(flag)

        var bigEndianLength = UInt32(body.count).bigEndian
        withUnsafeBytes(of: &bigEndianLength) { rawBuffer in
            frame.append(contentsOf: rawBuffer)
        }
        frame.append(body)
        return frame
    }

    public static func decode(_ frame: Data) throws -> Data {
        guard frame.count >= 5 else {
            throw BiliWireError.frameTooShort(frame.count)
        }

        let start = frame.startIndex
        let flag = frame[start]
        let b0 = UInt32(frame[frame.index(start, offsetBy: 1)])
        let b1 = UInt32(frame[frame.index(start, offsetBy: 2)])
        let b2 = UInt32(frame[frame.index(start, offsetBy: 3)])
        let b3 = UInt32(frame[frame.index(start, offsetBy: 4)])
        let length = Int((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)

        let expectedTotal = 5 + length
        guard frame.count >= expectedTotal else {
            throw BiliWireError.frameTruncated(expected: expectedTotal, actual: frame.count)
        }

        let bodyStart = frame.index(start, offsetBy: 5)
        let bodyEnd = frame.index(bodyStart, offsetBy: length)
        let body = Data(frame[bodyStart..<bodyEnd])

        switch flag {
        case 0:
            return body
        case 1:
            return try gunzip(body)
        default:
            throw BiliWireError.invalidCompressionFlag(flag)
        }
    }

    public static func gzip(_ data: Data) throws -> Data {
        var stream = z_stream()
        let initStatus = deflateInit2_(
            &stream,
            Z_DEFAULT_COMPRESSION,
            Z_DEFLATED,
            MAX_WBITS + 16,
            MAX_MEM_LEVEL,
            Z_DEFAULT_STRATEGY,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw BiliWireError.compressionFailed(initStatus)
        }
        defer { deflateEnd(&stream) }

        let chunkSize = 16_384
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let resultStatus: Int32 = data.withUnsafeBytes { rawInput -> Int32 in
            stream.avail_in = uInt(data.count)
            stream.next_in = rawInput.bindMemory(to: Bytef.self).baseAddress.map { UnsafeMutablePointer(mutating: $0) }

            var status: Int32 = Z_OK
            repeat {
                status = buffer.withUnsafeMutableBufferPointer { outBuf -> Int32 in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    let code = deflate(&stream, Z_FINISH)
                    let produced = chunkSize - Int(stream.avail_out)
                    if produced > 0, let base = outBuf.baseAddress {
                        output.append(base, count: produced)
                    }
                    return code
                }
            } while status == Z_OK

            return status
        }

        guard resultStatus == Z_STREAM_END else {
            throw BiliWireError.compressionFailed(resultStatus)
        }
        return output
    }

    public static func gunzip(_ data: Data) throws -> Data {
        guard !data.isEmpty else {
            throw BiliWireError.decompressionFailed(Z_DATA_ERROR)
        }

        var stream = z_stream()
        let initStatus = inflateInit2_(
            &stream,
            MAX_WBITS + 16,
            ZLIB_VERSION,
            Int32(MemoryLayout<z_stream>.size)
        )
        guard initStatus == Z_OK else {
            throw BiliWireError.decompressionFailed(initStatus)
        }
        defer { inflateEnd(&stream) }

        let chunkSize = 16_384
        var output = Data()
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let resultStatus: Int32 = data.withUnsafeBytes { rawInput -> Int32 in
            stream.avail_in = uInt(data.count)
            stream.next_in = rawInput.bindMemory(to: Bytef.self).baseAddress.map { UnsafeMutablePointer(mutating: $0) }

            var status: Int32 = Z_OK
            repeat {
                status = buffer.withUnsafeMutableBufferPointer { outBuf -> Int32 in
                    stream.next_out = outBuf.baseAddress
                    stream.avail_out = uInt(chunkSize)
                    let code = inflate(&stream, Z_NO_FLUSH)
                    let produced = chunkSize - Int(stream.avail_out)
                    if produced > 0, let base = outBuf.baseAddress {
                        output.append(base, count: produced)
                    }
                    return code
                }
            } while status == Z_OK

            return status
        }

        guard resultStatus == Z_STREAM_END else {
            throw BiliWireError.decompressionFailed(resultStatus)
        }
        return output
    }
}

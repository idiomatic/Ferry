// gzip (RFC 1952), as transcripts are kept: Apple's raw deflate
// (`NSData`'s `.zlib`) inside gzip's header and trailer, so the core, a
// browser, and `gzip` read them alike.

import Compression
import Foundation

public enum Gzip {
    public enum Failure: Error {
        case notGzip, damaged
        /// It unzips past the most asked.
        case tooLarge
    }

    public static func compress(_ data: Data) throws -> Data {
        let deflated = try (data as NSData).compressed(using: .zlib) as Data
        // ID, deflate, no flags, no time, maximum compression, Unix.
        var out = Data([0x1f, 0x8b, 8, 0, 0, 0, 0, 0, 2, 3])
        out.append(deflated)
        append32(&out, crc32(data))
        append32(&out, UInt32(truncatingIfNeeded: data.count))
        return out
    }

    /// `data` unzipped, refused (`tooLarge`) as soon as it passes `limit`
    /// bytes, so a small file unzipping to gigabytes (a gzip bomb) holds
    /// no more than `limit`.
    public static func decompress(_ data: Data, limit: Int) throws -> Data {
        let b = [UInt8](data)
        guard b.count >= 18, b[0] == 0x1f, b[1] == 0x8b, b[2] == 8 else { throw Failure.notGzip }
        let flags = b[3]
        var i = 10
        if flags & 4 != 0 { // extra field
            guard i + 2 <= b.count else { throw Failure.damaged }
            i += 2 + Int(b[i]) + Int(b[i + 1]) << 8
            guard i <= b.count else { throw Failure.damaged }
        }
        for bit: UInt8 in [8, 16] where flags & bit != 0 { // name, comment
            guard let nul = b[i...].firstIndex(of: 0) else { throw Failure.damaged }
            i = nul + 1
        }
        if flags & 2 != 0 { i += 2 } // header CRC
        guard i <= b.count - 8 else { throw Failure.damaged }
        var inflated = Data()
        let filter = try OutputFilter(.decompress, using: .zlib) { chunk in
            guard let chunk else { return }
            guard inflated.count + chunk.count <= limit else { throw Failure.tooLarge }
            inflated.append(chunk)
        }
        // Fed 64 KiB at a time; what it unzips comes in the filter's
        // buffers (64 KiB), each checked before it's kept.
        var at = i
        while at < b.count - 8 {
            let end = min(at + (64 << 10), b.count - 8)
            try filter.write(Data(b[at..<end]))
            at = end
        }
        try filter.finalize()
        let crc = read32(b, b.count - 8), size = read32(b, b.count - 4)
        guard crc == crc32(inflated), size == UInt32(truncatingIfNeeded: inflated.count) else { throw Failure.damaged }
        return inflated
    }

    private static let table: [UInt32] = (0..<256).map { n in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 != 0 ? 0xedb8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xffff_ffff
        data.withUnsafeBytes { raw in
            for byte in raw { c = table[Int((c ^ UInt32(byte)) & 0xff)] ^ (c >> 8) }
        }
        return c ^ 0xffff_ffff
    }

    private static func append32(_ d: inout Data, _ v: UInt32) {
        d.append(contentsOf: [UInt8(v & 0xff), UInt8(v >> 8 & 0xff), UInt8(v >> 16 & 0xff), UInt8(v >> 24)])
    }

    private static func read32(_ b: [UInt8], _ i: Int) -> UInt32 {
        UInt32(b[i]) | UInt32(b[i + 1]) << 8 | UInt32(b[i + 2]) << 16 | UInt32(b[i + 3]) << 24
    }
}

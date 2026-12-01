import Foundation
import zlib

// Deliberately narrow ZIP reader: exactly settings.json + manifest.json, no extraction to disk.
// Central/local agreement, CRC, raw deflate EOS and exact sizes are mandatory.
enum BoundedKelivoZIP {
    static let maximum = 2_097_152
    static func files(_ input: Data) throws -> [String: Data] {
        guard input.count >= 22, input.count <= maximum else { throw ImportFailure.archive }
        let b = [UInt8](input)
        func u16(_ p: Int) -> Int {
            guard p >= 0, p + 2 <= b.count else { return -1 }
            return Int(b[p]) | Int(b[p+1]) << 8
        }
        func u32(_ p: Int) -> Int {
            guard p >= 0, p + 4 <= b.count else { return -1 }
            return Int(b[p]) | Int(b[p+1]) << 8 | Int(b[p+2]) << 16 | Int(b[p+3]) << 24
        }
        // No comments, multi-disk or ZIP64. Thus EOCD must be the final 22 bytes.
        let end = b.count - 22
        guard u32(end) == 0x06054b50, u16(end+4) == 0, u16(end+6) == 0,
              u16(end+8) == 2, u16(end+10) == 2, u16(end+20) == 0 else { throw ImportFailure.archive }
        let central = u32(end+16), centralSize = u32(end+12)
        guard central + centralSize == end else { throw ImportFailure.archive }
        var p = central, result: [String: Data] = [:], regions: [(Int, Int)] = [], total = 0
        for _ in 0..<2 {
            guard p + 46 <= end, u32(p) == 0x02014b50, u16(p+34) == 0 else { throw ImportFailure.archive }
            let flags = u16(p+8), method = u16(p+10), crc = u32(p+16)
            let packed = u32(p+20), size = u32(p+24), nameSize = u16(p+28)
            let extra = u16(p+30), comment = u16(p+32), local = u32(p+42)
            guard flags == 0 || flags == 0x800, method == 0 || method == 8,
                  u16(p+6) <= 20, extra == 0, comment == 0,
                  size > 0, size <= maximum, packed > 0, size <= packed * 100,
                  nameSize <= 32, p+46+nameSize+extra+comment <= end else { throw ImportFailure.archive }
            guard let name = String(bytes: b[(p+46)..<(p+46+nameSize)], encoding: .utf8),
                  ["settings.json", "manifest.json"].contains(name), result[name] == nil else { throw ImportFailure.archive }
            guard local >= 0, local+30 <= central, u32(local) == 0x04034b50, u16(local+6) == flags, u16(local+8) == method,
                  u32(local+14) == crc, u32(local+18) == packed, u32(local+22) == size,
                  u16(local+26) == nameSize else { throw ImportFailure.archive }
            let localExtra = u16(local+28), start = local+30+nameSize+localExtra
            guard localExtra == 0, u16(local+4) == u16(p+6), local >= 0, start <= central, start+packed <= central,
                  Array(b[(local+30)..<(local+30+nameSize)]) == Array(name.utf8),
                  !regions.contains(where: { local < $0.1 && start+packed > $0.0 }) else { throw ImportFailure.archive }
            regions.append((local,start+packed)); total += size
            guard total <= maximum else { throw ImportFailure.archive }
            let compressed = Array(b[start..<(start+packed)])
            let output: [UInt8]
            if method == 0 {
                guard packed == size else { throw ImportFailure.archive }; output = compressed
            } else {
                var stream = z_stream(), buffer = [UInt8](repeating: 0, count: size+1)
                guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw ImportFailure.archive }
                defer { inflateEnd(&stream) }
                let status = compressed.withUnsafeBytes { source in
                    buffer.withUnsafeMutableBytes { target -> Int32 in
                        stream.next_in = UnsafeMutablePointer<Bytef>(mutating: source.bindMemory(to: Bytef.self).baseAddress!)
                        stream.avail_in = uInt(packed)
                        stream.next_out = target.bindMemory(to: Bytef.self).baseAddress!
                        stream.avail_out = uInt(size+1)
                        return inflate(&stream, Z_FINISH)
                    }
                }
                guard status == Z_STREAM_END, Int(stream.total_out) == size, Int(stream.total_in) == packed else { throw ImportFailure.archive }
                output = Array(buffer.prefix(size))
            }
            let actualCRC = output.withUnsafeBytes { crc32(0, $0.bindMemory(to: Bytef.self).baseAddress, uInt(size)) }
            guard Int(actualCRC) == crc else { throw ImportFailure.archive }
            result[name] = Data(output); p += 46+nameSize+extra+comment
        }
        let sorted = regions.sorted { $0.0 < $1.0 }
        guard p == end, sorted[0].0 == 0, sorted[0].1 == sorted[1].0, sorted[1].1 == central,
              result.count == 2 else { throw ImportFailure.archive }
        return result
    }
}

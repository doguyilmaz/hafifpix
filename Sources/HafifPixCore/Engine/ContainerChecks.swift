import Foundation
import zlib

enum ContainerChecks {
    static func complete(_ url: URL, format: ImageFormat) -> Bool {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count >= 12 else { return false }
        switch format {
        case .png:
            return data.withUnsafeBytes { raw in
                var offset = 8
                var hasData = false
                while offset <= raw.count - 12 {
                    let length = Int(raw.loadUnaligned(fromByteOffset: offset, as: UInt32.self).bigEndian)
                    guard length <= raw.count - offset - 12, length <= Int(Int32.max) else { return false }
                    let tag = raw.loadUnaligned(fromByteOffset: offset + 4, as: UInt32.self).bigEndian
                    let stored = raw.loadUnaligned(fromByteOffset: offset + 8 + length, as: UInt32.self).bigEndian
                    let start = raw.bindMemory(to: UInt8.self).baseAddress!.advanced(by: offset + 4)
                    guard crc32(0, start, UInt32(length + 4)) == stored else { return false }
                    if tag == 0x49444154 { hasData = true } // IDAT
                    offset += 12 + length
                    if tag == 0x49454E44 { return length == 0 && hasData && offset == raw.count } // IEND
                }
                return false
            }
        case .jpeg: return data.suffix(2).elementsEqual([0xff, 0xd9])
        case .gif: return data.last == 0x3b
        case .webp: return webPCodec(data) != nil
        default: return true
        }
    }

    static func webPCodec(_ data: Data, visit: ((String, Range<Int>) -> Void)? = nil) -> String? {
        data.withUnsafeBytes { raw in
            guard raw.count >= 20, raw.prefix(4).elementsEqual("RIFF".utf8), raw[8..<12].elementsEqual("WEBP".utf8),
                  Int(raw.loadUnaligned(fromByteOffset: 4, as: UInt32.self).littleEndian) + 8 == raw.count
            else { return nil }
            var codec: String?
            var offset = 12
            while offset <= raw.count - 8 {
                let chunk = String(decoding: raw[offset..<(offset + 4)], as: UTF8.self)
                let length = Int(raw.loadUnaligned(fromByteOffset: offset + 4, as: UInt32.self).littleEndian)
                if ["VP8 ", "VP8L", "ANMF"].contains(chunk) { codec = chunk }
                let end = offset + 8 + length + (length & 1)
                guard end <= raw.count else { return nil }
                visit?(chunk, offset..<end)
                offset = end
            }
            return offset == raw.count ? codec : nil
        }
    }
}

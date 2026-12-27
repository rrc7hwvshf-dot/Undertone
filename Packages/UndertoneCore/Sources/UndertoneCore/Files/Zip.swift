import Foundation

/// A small ZIP reader and writer. Entries are written uncompressed; reading supports stored and deflated entries,
/// which covers DOCX files from Word, Pages and Google Docs.
public enum Zip {
    public struct Entry: Equatable, Sendable {
        public let name: String
        public let data: Data
        public init(_ name: String, _ data: Data) { self.name = name; self.data = data }
        public init(_ name: String, _ text: String) { self.init(name, Data(text.utf8)) }
    }

    public enum ZipError: LocalizedError { case notZip, damaged, unsupported
        public var errorDescription: String? {
            switch self {
            case .notZip: return "This file isn't in a format Undertone can open."
            case .damaged: return "This file is damaged and can't be read completely."
            case .unsupported: return "This file uses a kind of compression Undertone doesn't support."
            }
        }
    }

    private static let crcTable: [UInt32] = (0..<256).map { n in
        (0..<8).reduce(UInt32(n)) { c, _ in c & 1 == 1 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
    }

    public static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        data.withUnsafeBytes { raw in for b in raw { c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8) } }
        return c ^ 0xFFFFFFFF
    }

    public static func write(_ entries: [Entry]) -> Data {
        var out = Data(), central = Data()
        func le16(_ v: Int, _ d: inout Data) { d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF)) }
        func le32(_ v: Int, _ d: inout Data) { le16(v & 0xFFFF, &d); le16((v >> 16) & 0xFFFF, &d) }
        for e in entries {
            let name = Data(e.name.utf8), crc = Int(crc32(e.data)), offset = out.count
            le32(0x04034b50, &out); le16(20, &out); le16(0x0800, &out); le16(0, &out); le16(0, &out); le16(0x21, &out)
            le32(crc, &out); le32(e.data.count, &out); le32(e.data.count, &out); le16(name.count, &out); le16(0, &out)
            out.append(name); out.append(e.data)
            le32(0x02014b50, &central); le16(20, &central); le16(20, &central); le16(0x0800, &central); le16(0, &central)
            le16(0, &central); le16(0x21, &central); le32(crc, &central); le32(e.data.count, &central); le32(e.data.count, &central)
            le16(name.count, &central); le16(0, &central); le16(0, &central); le16(0, &central); le16(0, &central)
            le32(0, &central); le32(offset, &central)
            central.append(name)
        }
        let start = out.count
        out.append(central)
        le32(0x06054b50, &out); le16(0, &out); le16(0, &out); le16(entries.count, &out); le16(entries.count, &out)
        le32(central.count, &out); le32(start, &out); le16(0, &out)
        return out
    }

    public static func read(_ data: Data) throws -> [Entry] {
        let b = [UInt8](data)
        func u16(_ i: Int) -> Int { i + 1 < b.count ? Int(b[i]) | Int(b[i + 1]) << 8 : 0 }
        func u32(_ i: Int) -> Int { u16(i) | u16(i + 2) << 16 }
        guard b.count >= 22, u32(0) == 0x04034b50 || u32(0) == 0x06054b50 else { throw ZipError.notZip }
        var end = b.count - 22
        while end >= 0, u32(end) != 0x06054b50 { end -= 1 }
        guard end >= 0 else { throw ZipError.damaged }
        var p = u32(end + 16)
        var out: [Entry] = []
        for _ in 0..<u16(end + 10) {
            guard p + 46 <= b.count, u32(p) == 0x02014b50 else { throw ZipError.damaged }
            let method = u16(p + 10), crc = UInt32(truncatingIfNeeded: u32(p + 16)), packed = u32(p + 20), full = u32(p + 24)
            let nameLength = u16(p + 28), local = u32(p + 42)
            guard p + 46 + nameLength <= b.count, local + 30 <= b.count else { throw ZipError.damaged }
            let name = String(decoding: b[(p + 46)..<(p + 46 + nameLength)], as: UTF8.self)
            let start = local + 30 + u16(local + 26) + u16(local + 28)
            guard start + packed <= b.count, full <= 256 << 20 else { throw ZipError.damaged }
            let body = Array(b[start..<(start + packed)])
            let content: Data
            switch method {
            case 0: content = Data(body)
            case 8: content = Data(try Inflate.run(body, expected: full))
            default: throw ZipError.unsupported
            }
            guard crc32(content) == crc else { throw ZipError.damaged }
            if !name.hasSuffix("/") { out.append(Entry(name, content)) }
            p += 46 + nameLength + u16(p + 30) + u16(p + 32)
        }
        return out
    }
}

/// RFC 1951 decompression.
enum Inflate {
    private struct Huffman {
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [Int]
        init(_ lengths: [Int]) {
            for l in lengths { counts[l] += 1 }
            counts[0] = 0
            var offsets = [Int](repeating: 0, count: 16)
            for i in 1..<15 { offsets[i + 1] = offsets[i] + counts[i] }
            symbols = [Int](repeating: 0, count: lengths.count)
            for (s, l) in lengths.enumerated() where l != 0 { symbols[offsets[l]] = s; offsets[l] += 1 }
        }
    }

    private static let lengthBase = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distBase = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distExtra = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    private static let order = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]

    static func run(_ input: [UInt8], expected: Int) throws -> [UInt8] {
        var out: [UInt8] = []
        out.reserveCapacity(expected)
        var pos = 0, bitBuffer = 0, bitCount = 0

        func bits(_ n: Int) throws -> Int {
            while bitCount < n {
                guard pos < input.count else { throw Zip.ZipError.damaged }
                bitBuffer |= Int(input[pos]) << bitCount
                pos += 1; bitCount += 8
            }
            let v = bitBuffer & ((1 << n) - 1)
            bitBuffer >>= n; bitCount -= n
            return v
        }
        func decode(_ h: Huffman) throws -> Int {
            var code = 0, first = 0, index = 0
            for len in 1...15 {
                code |= try bits(1)
                let count = h.counts[len]
                if code - count < first { return h.symbols[index + (code - first)] }
                index += count; first += count
                first <<= 1; code <<= 1
            }
            throw Zip.ZipError.damaged
        }

        var last = false
        while !last {
            last = try bits(1) == 1
            switch try bits(2) {
            case 0:
                bitBuffer = 0; bitCount = 0
                guard pos + 4 <= input.count else { throw Zip.ZipError.damaged }
                let n = Int(input[pos]) | Int(input[pos + 1]) << 8
                pos += 4
                guard pos + n <= input.count else { throw Zip.ZipError.damaged }
                out.append(contentsOf: input[pos..<(pos + n)])
                pos += n
            case let type where type == 1 || type == 2:
                let lit: Huffman, dist: Huffman
                if type == 1 {
                    lit = Huffman((0..<288).map { $0 < 144 ? 8 : $0 < 256 ? 9 : $0 < 280 ? 7 : 8 })
                    dist = Huffman([Int](repeating: 5, count: 30))
                } else {
                    let nlen = try bits(5) + 257, ndist = try bits(5) + 1, ncode = try bits(4) + 4
                    var lengths = [Int](repeating: 0, count: 19)
                    for i in 0..<ncode { lengths[order[i]] = try bits(3) }
                    let codes = Huffman(lengths)
                    lengths = []
                    while lengths.count < nlen + ndist {
                        let s = try decode(codes)
                        if s < 16 { lengths.append(s); continue }
                        let value: Int, times: Int
                        if s == 16 {
                            guard let l = lengths.last else { throw Zip.ZipError.damaged }
                            value = l; times = 3 + (try bits(2))
                        } else { value = 0; times = s == 17 ? 3 + (try bits(3)) : 11 + (try bits(7)) }
                        lengths.append(contentsOf: repeatElement(value, count: times))
                    }
                    guard lengths.count == nlen + ndist else { throw Zip.ZipError.damaged }
                    lit = Huffman(Array(lengths[0..<nlen])); dist = Huffman(Array(lengths[nlen...]))
                }
                while true {
                    let s = try decode(lit)
                    if s < 256 { out.append(UInt8(s)); continue }
                    if s == 256 { break }
                    guard s - 257 < 29 else { throw Zip.ZipError.damaged }
                    let length = lengthBase[s - 257] + (try bits(lengthExtra[s - 257]))
                    let d = try decode(dist)
                    guard d < 30 else { throw Zip.ZipError.damaged }
                    let distance = distBase[d] + (try bits(distExtra[d]))
                    guard distance <= out.count, out.count + length <= 256 << 20 else { throw Zip.ZipError.damaged }
                    for _ in 0..<length { out.append(out[out.count - distance]) }
                }
            default: throw Zip.ZipError.damaged
            }
        }
        return out
    }
}

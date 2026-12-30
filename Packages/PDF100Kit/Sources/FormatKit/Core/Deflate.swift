import Foundation

/// Raw DEFLATE (RFC 1951) in Swift, so ZIP files behave the same on every platform without a zlib module map.
enum Deflate {
    // MARK: Decompress

    /// Unpacks `input`. Stops with `.tooLarge` once the output passes `limit`, so a zip bomb never fills memory.
    static func inflate(_ input: Data, sizeHint: Int = 0, limit: Int) throws -> Data {
        var out = Output(capacity: min(max(sizeHint, 1024), min(limit, 64 << 20)), limit: limit)
        do {
            try input.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
                var bits = BitReader(raw)
                try run(&bits, &out)
            }
        } catch { out.discard(); throw error }
        return out.finish()
    }

    private struct Output {
        var base: UnsafeMutablePointer<UInt8>
        var count = 0
        var capacity: Int
        let limit: Int
        init(capacity: Int, limit: Int) {
            self.capacity = max(capacity, 64)
            self.limit = limit
            base = .allocate(capacity: self.capacity)
        }
        mutating func reserve(_ extra: Int) throws {
            let need = count + extra
            if need <= capacity { return }
            guard need <= limit else { throw FormatError(.tooLarge, "This file unpacks to more data than the app can handle.") }
            let next = max(need, min(capacity * 2, limit))
            let bigger = UnsafeMutablePointer<UInt8>.allocate(capacity: next)
            bigger.update(from: base, count: count)
            base.deallocate()
            base = bigger; capacity = next
        }
        func discard() { base.deallocate() }
        func finish() -> Data {
            defer { base.deallocate() }
            return Data(bytes: base, count: count)
        }
    }

    private struct BitReader {
        let bytes: UnsafeRawBufferPointer
        var position = 0
        var buffer: UInt64 = 0
        var available = 0
        /// Zero bits added after the end of the input. Using any of them means the data was cut off.
        var padding = 0
        init(_ bytes: UnsafeRawBufferPointer) { self.bytes = bytes }

        @inline(__always) mutating func fill() {
            while available <= 56 {
                if position < bytes.count {
                    buffer |= UInt64(bytes[position]) << UInt64(available)
                    position += 1
                } else { padding += 8 }
                available += 8
            }
        }
        @inline(__always) mutating func drop(_ n: Int) { buffer >>= UInt64(n); available -= n }
        @inline(__always) mutating func take(_ n: Int) -> Int {
            let v = Int(buffer & ((1 << UInt64(n)) - 1))
            drop(n)
            return v
        }
        var overrun: Bool { padding > available }
        mutating func alignToByte() { drop(available & 7) }
    }

    /// Huffman codes up to 10 bits are one lookup. Longer ones walk the canonical code.
    private struct Table {
        static let fast = 10
        var lookup = [UInt16](repeating: 0, count: 1 << Table.fast)
        var counts = [Int](repeating: 0, count: 16)
        var symbols: [UInt16] = []

        init(_ lengths: ArraySlice<UInt8>) throws {
            for l in lengths { counts[Int(l)] += 1 }
            counts[0] = 0
            var left = 1
            for l in 1...15 { left = left << 1 - counts[l]; if left < 0 { throw damaged } }
            var offsets = [Int](repeating: 0, count: 17), next = [Int](repeating: 0, count: 17)
            for l in 1...15 { offsets[l + 1] = offsets[l] + counts[l]; next[l + 1] = (next[l] + counts[l]) << 1 }
            symbols = [UInt16](repeating: 0, count: lengths.count)
            for (s, length) in lengths.enumerated() where length > 0 {
                let l = Int(length)
                symbols[offsets[l]] = UInt16(s); offsets[l] += 1
                let code = next[l]; next[l] += 1
                guard l <= Table.fast else { continue }
                var reversed = 0
                for b in 0..<l where code >> b & 1 == 1 { reversed |= 1 << (l - 1 - b) }
                let entry = UInt16(s << 4 | l)
                var i = reversed
                while i < 1 << Table.fast { lookup[i] = entry; i += 1 << l }
            }
        }
        /// Needs at least 15 bits in the reader.
        @inline(__always) func decode(_ r: inout BitReader) throws -> Int {
            let e = lookup[Int(r.buffer & UInt64(1 << Table.fast - 1))]
            if e != 0 { r.drop(Int(e & 15)); return Int(e >> 4) }
            return try slow(&r)
        }
        private func slow(_ r: inout BitReader) throws -> Int {
            var code = 0, first = 0, index = 0
            for l in 1...15 {
                code |= Int(r.buffer >> UInt64(l - 1) & 1)
                let n = counts[l]
                if code - first < n { r.drop(l); return Int(symbols[index + code - first]) }
                index += n; first = (first + n) << 1; code <<= 1
            }
            throw damaged
        }
    }

    private static let damaged = FormatError(.damaged, "The file is damaged or incomplete.")
    private static let lengthBase: [Int] = [3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83, 99, 115, 131, 163, 195, 227, 258]
    private static let lengthExtra: [Int] = [0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5, 5, 0]
    private static let distanceBase: [Int] = [1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577]
    private static let distanceExtra: [Int] = [0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13]
    private static let codeOrder: [Int] = [16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15]
    private static let fixedLengths: [UInt8] = (0..<288).map { $0 < 144 ? 8 : $0 < 256 ? 9 : $0 < 280 ? 7 : 8 }

    private static func run(_ r: inout BitReader, _ out: inout Output) throws {
        var last = false
        while !last {
            r.fill()
            last = r.take(1) == 1
            switch r.take(2) {
            case 0:
                r.alignToByte()
                r.fill()
                let n = r.take(16), check = r.take(16)
                guard n == ~check & 0xFFFF, !r.overrun else { throw damaged }
                // The bit buffer holds whole bytes now, so step back to the first unread one.
                let start = r.position - (r.available - r.padding) / 8
                guard start >= 0, start + n <= r.bytes.count else { throw damaged }
                try out.reserve(n)
                if n > 0, let source = r.bytes.baseAddress { memcpy(out.base + out.count, source + start, n) }
                out.count += n
                r.position = start + n; r.buffer = 0; r.available = 0; r.padding = 0
            case 1: try codes(&r, &out, fixed.literals, fixed.distances)
            case 2:
                let (l, d) = try dynamic(&r)
                try codes(&r, &out, l, d)
            default: throw damaged
            }
            if r.overrun { throw damaged }
        }
    }

    private static let fixed: (literals: Table, distances: Table) = {
        // These lengths are constants that always form a valid code.
        let l = try! Table(fixedLengths[...]), d = try! Table([UInt8](repeating: 5, count: 30)[...])
        return (l, d)
    }()

    private static func dynamic(_ r: inout BitReader) throws -> (Table, Table) {
        r.fill()
        let literals = r.take(5) + 257, distances = r.take(5) + 1, codes = r.take(4) + 4
        guard literals <= 286, distances <= 30 else { throw damaged }
        var small = [UInt8](repeating: 0, count: 19)
        for i in 0..<codes { r.fill(); small[codeOrder[i]] = UInt8(r.take(3)) }
        let table = try Table(small[...])
        var lengths = [UInt8](repeating: 0, count: literals + distances)
        var i = 0
        while i < lengths.count {
            r.fill()
            if r.overrun { throw damaged }
            let s = try table.decode(&r)
            if s < 16 { lengths[i] = UInt8(s); i += 1; continue }
            var value: UInt8 = 0, count = 0
            switch s {
            case 16:
                guard i > 0 else { throw damaged }
                value = lengths[i - 1]; count = 3 + r.take(2)
            case 17: count = 3 + r.take(3)
            default: count = 11 + r.take(7)
            }
            guard i + count <= lengths.count else { throw damaged }
            for _ in 0..<count { lengths[i] = value; i += 1 }
        }
        guard lengths[256] != 0 else { throw damaged }
        return (try Table(lengths[..<literals]), try Table(lengths[literals...]))
    }

    private static func codes(_ r: inout BitReader, _ out: inout Output, _ literals: Table, _ distances: Table) throws {
        while true {
            r.fill()
            var s = try literals.decode(&r)
            if s < 256 {
                try out.reserve(1)
                out.base[out.count] = UInt8(s); out.count += 1
                // Two short codes always fit in one refill.
                s = try literals.decode(&r)
                if s < 256 {
                    try out.reserve(1)
                    out.base[out.count] = UInt8(s); out.count += 1
                    if r.overrun { throw damaged }
                    continue
                }
                r.fill()
            }
            if r.overrun { throw damaged }
            if s == 256 { return }
            s -= 257
            guard s < 29 else { throw damaged }
            let length = lengthBase[s] + r.take(lengthExtra[s])
            let d = try distances.decode(&r)
            guard d < 30 else { throw damaged }
            r.fill()
            let distance = distanceBase[d] + r.take(distanceExtra[d])
            guard distance <= out.count else { throw damaged }
            try out.reserve(length)
            let to = out.base + out.count, from = to - distance
            if distance >= length { memcpy(to, from, length) } else { for i in 0..<length { to[i] = from[i] } }
            out.count += length
        }
    }

    // MARK: Compress

    /// Packs `input` with hash chains, lazy matching and per block Huffman codes, close to zlib's default level.
    static func deflate(_ input: Data) -> Data {
        var w = BitWriter()
        w.bytes.reserveCapacity(input.count / 2 + 64)
        input.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in Compressor(raw).run(&w) }
        return w.finish()
    }

    private struct BitWriter {
        var bytes: [UInt8] = []
        var buffer: UInt64 = 0
        var used = 0
        @inline(__always) mutating func put(_ value: Int, _ n: Int) {
            buffer |= UInt64(value) << UInt64(used); used += n
            while used >= 8 { bytes.append(UInt8(truncatingIfNeeded: buffer)); buffer >>= 8; used -= 8 }
        }
        mutating func align() { if used > 0 { bytes.append(UInt8(truncatingIfNeeded: buffer)); buffer = 0; used = 0 } }
        mutating func finish() -> Data { align(); return Data(bytes) }
    }

    private struct Compressor {
        let raw: UnsafeRawBufferPointer
        init(_ raw: UnsafeRawBufferPointer) { self.raw = raw }
        static let window = 32768, hashBits = 15, maxChain = 64, goodLength = 32, blockSymbols = 32768

        func run(_ w: inout BitWriter) {
            let n = raw.count
            guard n > 0, let base = raw.bindMemory(to: UInt8.self).baseAddress else { w.put(1, 1); w.put(1, 2); w.put(0, 7); return }
            var head = [Int32](repeating: -1, count: 1 << Compressor.hashBits)
            var previous = [Int32](repeating: -1, count: Compressor.window)
            // Each symbol is a literal, or length << 16 | distance.
            var symbols: [UInt32] = []
            symbols.reserveCapacity(Compressor.blockSymbols + 2)
            var blockStart = 0
            head.withUnsafeMutableBufferPointer { head in previous.withUnsafeMutableBufferPointer { previous in
                func hash(_ i: Int) -> Int {
                    let v = UInt32(base[i]) | UInt32(base[i + 1]) << 8 | UInt32(base[i + 2]) << 16
                    return Int((v &* 0x9E37_79B1) >> UInt32(32 - Compressor.hashBits))
                }
                func insert(_ i: Int) {
                    guard i + 2 < n else { return }
                    let h = hash(i)
                    previous[i & (Compressor.window - 1)] = head[h]; head[h] = Int32(truncatingIfNeeded: i)
                }
                func match(_ i: Int, longerThan minimum: Int) -> (length: Int, distance: Int) {
                    guard i + 2 < n else { return (0, 0) }
                    let most = min(258, n - i)
                    var best = minimum, distance = 0
                    var candidate = Int(head[hash(i)])
                    var chain = minimum >= Compressor.goodLength ? Compressor.maxChain / 4 : Compressor.maxChain
                    let oldest = i - Compressor.window
                    guard best < most else { return (0, 0) }
                    while candidate >= 0, candidate > oldest, candidate < i, chain > 0 {
                        if base[candidate + best] == base[i + best], base[candidate] == base[i] {
                            var l = 0
                            while l < most, base[candidate + l] == base[i + l] { l += 1 }
                            if l > best {
                                best = l; distance = i - candidate
                                if l == most { break }
                            }
                        }
                        let next = Int(previous[candidate & (Compressor.window - 1)])
                        if next >= candidate { break }
                        candidate = next; chain -= 1
                    }
                    return distance > 0 ? (best, distance) : (0, 0)
                }
                var i = 0
                var pending = (length: 0, distance: 0)
                var hasLiteral = false
                while i < n {
                    let found = match(i, longerThan: max(2, pending.length))
                    insert(i)
                    if pending.length >= 3, found.length <= pending.length {
                        // The match that starts one byte earlier wins.
                        symbols.append(UInt32(pending.length) << 16 | UInt32(pending.distance))
                        let end = i - 1 + pending.length
                        i += 1
                        while i < end { insert(i); i += 1 }
                        pending = (0, 0); hasLiteral = false
                    } else {
                        if hasLiteral { symbols.append(UInt32(base[i - 1])) }
                        pending = found.length == 3 && found.distance > 8192 ? (0, 0) : found
                        hasLiteral = true
                        i += 1
                    }
                    if symbols.count >= Compressor.blockSymbols {
                        let end = hasLiteral ? i - 1 : i
                        writeBlock(symbols, base, blockStart..<end, last: false, &w)
                        symbols.removeAll(keepingCapacity: true); blockStart = end
                    }
                }
                if hasLiteral { symbols.append(UInt32(base[n - 1])) }
            } }
            writeBlock(symbols, base, blockStart..<n, last: true, &w)
        }

        private static let lengthCode: [UInt8] = {
            var t = [UInt8](repeating: 0, count: 259)
            for c in 0..<29 { for l in Deflate.lengthBase[c]..<(c < 28 ? Deflate.lengthBase[c + 1] : 259) { t[l] = UInt8(c) } }
            t[258] = 28
            return t
        }()
        private static let distanceCode: [UInt8] = {
            var t = [UInt8](repeating: 0, count: 32769)
            for c in 0..<30 { for d in Deflate.distanceBase[c]..<(c < 29 ? Deflate.distanceBase[c + 1] : 32769) { t[d] = UInt8(c) } }
            return t
        }()

        private func writeBlock(_ symbols: [UInt32], _ base: UnsafePointer<UInt8>, _ range: Range<Int>, last: Bool, _ w: inout BitWriter) {
            var literalCounts = [Int](repeating: 0, count: 286), distanceCounts = [Int](repeating: 0, count: 30)
            literalCounts[256] = 1
            var extra = 0
            for s in symbols {
                if s < 65536 { literalCounts[Int(s)] += 1; continue }
                let l = Int(Self.lengthCode[Int(s >> 16)]), d = Int(Self.distanceCode[Int(s & 0xFFFF)])
                literalCounts[257 + l] += 1; distanceCounts[d] += 1
                extra += Deflate.lengthExtra[l] + Deflate.distanceExtra[d]
            }
            var literalLengths = Self.lengths(literalCounts, limit: 15), distanceLengths = Self.lengths(distanceCounts, limit: 15)
            // Some old readers reject a block with fewer than two distance codes.
            if distanceLengths.filter({ $0 > 0 }).count < 2 {
                if distanceLengths[0] == 0 { distanceLengths[0] = 1 }
                if distanceLengths.filter({ $0 > 0 }).count < 2 { distanceLengths[1] = 1 }
                for i in distanceLengths.indices where distanceLengths[i] > 0 { distanceLengths[i] = 1 }
            }
            let literalTotal = max(257, (literalLengths.lastIndex { $0 > 0 } ?? 256) + 1)
            let distanceTotal = max(1, (distanceLengths.lastIndex { $0 > 0 } ?? 0) + 1)
            let runs = Self.runLengths(Array(literalLengths[..<literalTotal] + distanceLengths[..<distanceTotal]))
            var smallCounts = [Int](repeating: 0, count: 19)
            for r in runs { smallCounts[r.symbol] += 1 }
            let smallLengths = Self.lengths(smallCounts, limit: 7)
            let smallTotal = max(4, (Deflate.codeOrder.lastIndex { smallLengths[$0] > 0 } ?? 3) + 1)

            var dynamicBits = 14 + 3 * smallTotal + extra
            for r in runs { dynamicBits += Int(smallLengths[r.symbol]) + r.bits }
            var fixedBits = extra
            for (i, c) in literalCounts.enumerated() { dynamicBits += c * Int(literalLengths[i]); fixedBits += c * Int(Deflate.fixedLengths[i]) }
            for (i, c) in distanceCounts.enumerated() { dynamicBits += c * Int(distanceLengths[i]); fixedBits += c * 5 }
            let storedBits = (range.count + 5 * (range.count / 65535 + 1)) * 8

            if storedBits <= min(dynamicBits, fixedBits) {
                var at = range.lowerBound
                repeat {
                    let n = min(65535, range.upperBound - at)
                    w.put(last && at + n == range.upperBound ? 1 : 0, 1); w.put(0, 2); w.align()
                    w.put(n, 16); w.put(~n & 0xFFFF, 16)
                    w.bytes.append(contentsOf: UnsafeBufferPointer(start: base + at, count: n))
                    at += n
                } while at < range.upperBound
                return
            }
            w.put(last ? 1 : 0, 1)
            if fixedBits <= dynamicBits {
                w.put(1, 2)
                literalLengths = Array(Deflate.fixedLengths[..<286]); distanceLengths = [UInt8](repeating: 5, count: 30)
            } else {
                w.put(2, 2)
                w.put(literalTotal - 257, 5); w.put(distanceTotal - 1, 5); w.put(smallTotal - 4, 4)
                for i in 0..<smallTotal { w.put(Int(smallLengths[Deflate.codeOrder[i]]), 3) }
                let codes = Self.codes(smallLengths)
                for r in runs {
                    w.put(codes[r.symbol], Int(smallLengths[r.symbol]))
                    if r.bits > 0 { w.put(r.value, r.bits) }
                }
            }
            // The fixed code numbers 288 symbols, so the canonical codes come from the full list.
            let literalCodes = fixedBits <= dynamicBits ? Self.codes(Deflate.fixedLengths) : Self.codes(literalLengths)
            let distanceCodes = Self.codes(distanceLengths)
            for s in symbols {
                if s < 65536 { w.put(literalCodes[Int(s)], Int(literalLengths[Int(s)])); continue }
                let length = Int(s >> 16), distance = Int(s & 0xFFFF)
                let l = Int(Self.lengthCode[length]), d = Int(Self.distanceCode[distance])
                w.put(literalCodes[257 + l], Int(literalLengths[257 + l]))
                if Deflate.lengthExtra[l] > 0 { w.put(length - Deflate.lengthBase[l], Deflate.lengthExtra[l]) }
                w.put(distanceCodes[d], Int(distanceLengths[d]))
                if Deflate.distanceExtra[d] > 0 { w.put(distance - Deflate.distanceBase[d], Deflate.distanceExtra[d]) }
            }
            w.put(literalCodes[256], Int(literalLengths[256]))
        }

        private static func runLengths(_ lengths: [UInt8]) -> [(symbol: Int, value: Int, bits: Int)] {
            var out: [(symbol: Int, value: Int, bits: Int)] = []
            var i = 0
            while i < lengths.count {
                let v = lengths[i]
                var n = 1
                while i + n < lengths.count, lengths[i + n] == v { n += 1 }
                i += n
                if v == 0 {
                    while n >= 11 { let k = min(n, 138); out.append((18, k - 11, 7)); n -= k }
                    if n >= 3 { out.append((17, n - 3, 3)); n = 0 }
                } else {
                    out.append((Int(v), 0, 0)); n -= 1
                    while n >= 3 { let k = min(n, 6); out.append((16, k - 3, 2)); n -= k }
                }
                for _ in 0..<n { out.append((Int(v), 0, 0)) }
            }
            return out
        }

        /// Code lengths for the given counts. Codes past `limit` are shortened, then the tree is balanced again.
        private static func lengths(_ counts: [Int], limit: Int) -> [UInt8] {
            var out = [UInt8](repeating: 0, count: counts.count)
            let used = counts.indices.filter { counts[$0] > 0 }.sorted { (counts[$0], $0) < (counts[$1], $1) }
            guard used.count > 1 else { if let only = used.first { out[only] = 1 }; return out }
            // Two queue Huffman: leaves are sorted, inner nodes are made in order.
            var weights = used.map { counts[$0] }, parents = [Int](repeating: 0, count: 2 * used.count - 1)
            var leaf = 0, inner = used.count
            for node in used.count..<(2 * used.count - 1) {
                func take() -> Int {
                    if leaf < used.count, inner >= node || weights[leaf] <= weights[inner] { leaf += 1; return leaf - 1 }
                    inner += 1; return inner - 1
                }
                let a = take(), b = take()
                parents[a] = node; parents[b] = node
                weights.append(weights[a] + weights[b])
            }
            var depth = [Int](repeating: 0, count: parents.count)
            var perLength = [Int](repeating: 0, count: limit + 1)
            for i in stride(from: parents.count - 2, through: 0, by: -1) {
                depth[i] = depth[parents[i]] + 1
                if i < used.count { perLength[min(depth[i], limit)] += 1 }
            }
            var total = 0
            for l in 1...limit { total += perLength[l] << (limit - l) }
            while total > 1 << limit {
                perLength[limit] -= 1
                for l in stride(from: limit - 1, through: 1, by: -1) where perLength[l] > 0 {
                    perLength[l] -= 1; perLength[l + 1] += 2
                    break
                }
                total -= 1
            }
            var i = 0
            for l in stride(from: limit, through: 1, by: -1) { for _ in 0..<perLength[l] { out[used[i]] = UInt8(l); i += 1 } }
            return out
        }

        /// Canonical codes with their bits reversed, ready to write.
        private static func codes(_ lengths: [UInt8]) -> [Int] {
            var next = [Int](repeating: 0, count: 17), counts = [Int](repeating: 0, count: 17)
            for l in lengths where l > 0 { counts[Int(l)] += 1 }
            for l in 1...15 { next[l + 1] = (next[l] + counts[l]) << 1 }
            return lengths.map { length in
                let l = Int(length)
                guard l > 0 else { return 0 }
                let code = next[l]; next[l] += 1
                var reversed = 0
                for b in 0..<l where code >> b & 1 == 1 { reversed |= 1 << (l - 1 - b) }
                return reversed
            }
        }
    }
}

enum CRC32 {
    private static let tables: [[UInt32]] = {
        var t = [[UInt32]](repeating: [UInt32](repeating: 0, count: 256), count: 8)
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB8_8320 ^ c >> 1 : c >> 1 }
            t[0][i] = c
        }
        for i in 0..<256 { for k in 1..<8 { t[k][i] = t[k - 1][i] >> 8 ^ t[0][Int(t[k - 1][i] & 255)] } }
        return t
    }()
    private static let flat: [UInt32] = tables.flatMap { $0 }

    static func of(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFF_FFFF
        flat.withUnsafeBufferPointer { t in
            data.withUnsafeBytes { (p: UnsafeRawBufferPointer) in
                var i = 0
                let n = p.count
                while i + 8 <= n {
                    let a = c ^ (UInt32(p[i]) | UInt32(p[i + 1]) << 8 | UInt32(p[i + 2]) << 16 | UInt32(p[i + 3]) << 24)
                    let low = t[1792 + Int(a & 255)] ^ t[1536 + Int(a >> 8 & 255)] ^ t[1280 + Int(a >> 16 & 255)] ^ t[1024 + Int(a >> 24)]
                    let high = t[768 + Int(p[i + 4])] ^ t[512 + Int(p[i + 5])] ^ t[256 + Int(p[i + 6])] ^ t[Int(p[i + 7])]
                    c = low ^ high
                    i += 8
                }
                while i < n { c = c >> 8 ^ t[Int((c ^ UInt32(p[i])) & 255)]; i += 1 }
            }
        }
        return ~c
    }
}

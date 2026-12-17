import Foundation

/// Native binary.tsx algorithms at OneShot UI0.13.0,83a885a. No parsing of
/// executable/file formats is implied by these byte/entropy utilities.
public enum UIBinaryAlgorithms {
    public enum ByteClass: String, Sendable, CaseIterable { case null, ascii, control, high }
    public enum CopyFormat: String, Sendable, CaseIterable { case hex, c, base64, text }
    public enum StringEncoding: String, Sendable { case ascii, utf16le }
    public struct FoundString: Sendable, Equatable {
        public let offset, length: Int, text: String, encoding: StringEncoding
    }
    public struct EntropyRegion: Sendable, Equatable {
        public let range: UIByteRange, maximum, mean: Double, firstWindow, lastWindow: Int
        public var size: Int { range.count }
    }
    public struct Decoded: Sendable {
        public let u8: UInt8?, i8: Int8?, u16: UInt16?, i16: Int16?, u32: UInt32?, i32: Int32?, u64: UInt64?,
            i64: Int64?, f32: Float?, f64: Double?, unix32: String?, unix64: String?, varint: UIBinaryUnsigned?,
            varintLength: Int?, binary: String?
        public var zigzag: String? { varint?.zigzag }
    }
    public static let hexBytes = (0..<256).map { String(format: "%02X", $0) }
    public static func hex(_ value: Int, width: Int = 0) -> String {
        let text = String(max(0, value), radix: 16).uppercased()
        return String(repeating: "0", count: max(0, min(32, width) - text.count)) + text
    }
    public static func classify(_ byte: UInt8) -> ByteClass {
        byte == 0
            ? .null
            : ((byte >= 32 && byte < 127) || byte == 9 || byte == 10 || byte == 13)
                ? .ascii : byte < 128 ? .control : .high
    }
    public static func printable(_ byte: UInt8) -> Bool { byte >= 32 && byte < 127 }
    public static func section(at offset: Int, in sections: [UIBinarySection]) -> UIBinarySection? {
        sections.filter { $0.offset >= 0 && $0.size > 0 && $0.range.contains(offset) }.min { $0.size < $1.size }
    }
    public static func sectionColor(_ index: Int, sections: [UIBinarySection]) -> Ink {
        if sections.indices.contains(index), let color = sections[index].color { return color }
        let colors: [Ink] = [.success, .accent, .syntaxString, .warning, .muted, .danger, .syntaxNumber, .accent]
        return colors[max(0, index) % colors.count]
    }
    public static func entropyColor(_ bits: Double, palette: UIBinaryPalette = .init()) -> Ink {
        palette.entropyColor(bits, quantized: true)
    }
    public static func entropy(_ data: UIBinaryBuffer, start: Int = 0, end: Int? = nil) -> Double {
        let r = UIByteRange(start, end ?? data.count).clipped(to: data.count)
        guard r.count > 0 else { return 0 }
        return data.withBytes { b in
            var counts = [Int](repeating: 0, count: 256)
            for i in r.start..<r.end { counts[Int(b[i])] += 1 }
            let sum = counts.reduce(0.0) { $0 + ($1 > 0 ? Double($1) * log2(Double($1)) : 0) }
            return min(8, max(0, log2(Double(r.count)) - sum / Double(r.count)))
        }
    }
    public static func entropyWindows(
        _ data: UIBinaryBuffer, windowSize: Int = 512, step: Int? = nil, centered: Bool = false,
        range: UIByteRange? = nil, shouldContinue: (() -> Bool)? = nil
    ) -> [Float] {
        let r = (range ?? .init(0, data.count)).clipped(to: data.count)
        let n = r.count
        let w = max(1, windowSize)
        let st = max(1, step ?? w)
        guard n > 0 else { return [] }
        let count = (n - 1) / st + 1
        let limit = min(n, w)
        var diff = [Double](repeating: 0, count: limit + 1)
        if limit > 0 {
            for c in 0..<limit {
                diff[c] = Double(c + 1) * log2(Double(c + 1)) - (c > 0 ? Double(c) * log2(Double(c)) : 0)
            }
        }
        let shift = centered ? Int(floor((Double(st) - Double(w)) / 2)) : 0
        return data.withBytes { b in
            var out = [Float](repeating: 0, count: count)
            var counts = [Int](repeating: 0, count: 256)
            var lo = 0
            var hi = 0
            var sum = 0.0
            for i in 0..<count {
                if i % 32 == 0, shouldContinue?() == false { return [] }
                let position = (i * st).addingReportingOverflow(shift)
                let raw = position.overflow ? n : position.partialValue
                let a = max(0, min(n, raw))
                let z = max(a, min(n, raw.addingReportingOverflow(w).overflow ? n : raw + w))
                if a >= hi {
                    if hi > lo {
                        counts = [Int](repeating: 0, count: 256)
                        sum = 0
                    }
                    lo = a
                    hi = a
                }
                while lo < a {
                    let v = Int(b[r.start + lo])
                    let c = counts[v]
                    sum -= diff[c - 1]
                    counts[v] = c - 1
                    lo += 1
                }
                while hi < z {
                    let v = Int(b[r.start + hi])
                    let c = counts[v]
                    sum += diff[c]
                    counts[v] = c + 1
                    hi += 1
                }
                let size = z - a
                out[i] = size > 0 ? Float(min(8, max(0, log2(Double(size)) - sum / Double(size)))) : 0
            }
            return out
        }
    }
    public static func regions(
        _ entropy: [Float], windowSize: Int = 512, step: Int? = nil, threshold: Double = 7.2, length: Int? = nil,
        gap: Int = 0
    ) -> [EntropyRegion] {
        guard threshold.isFinite else { return [] }
        let st = max(1, step ?? windowSize)
        let w = max(1, windowSize)
        let product = max(0, entropy.count - 1).multipliedReportingOverflow(by: st)
        let sum = product.partialValue.addingReportingOverflow(w)
        let total = max(
            0, length ?? (entropy.isEmpty ? 0 : product.overflow || sum.overflow ? Int.max : sum.partialValue))
        var out: [EntropyRegion] = []
        var i = 0
        while i < entropy.count {
            if !(Double(entropy[i]) >= threshold) {
                i += 1
                continue
            }
            var j = i
            var last = i
            var maximum = 0.0
            var sum = 0.0
            var count = 0
            while j < entropy.count && j - last - 1 <= max(0, gap) {
                if Double(entropy[j]) >= threshold {
                    if j > last + 1 {
                        for k in (last + 1)..<j {
                            sum += Double(entropy[k])
                            count += 1
                        }
                    }
                    last = j
                    maximum = max(maximum, Double(entropy[j]))
                    sum += Double(entropy[j])
                    count += 1
                }
                j += 1
            }
            let start = i.multipliedReportingOverflow(by: st)
            let lastStart = last.multipliedReportingOverflow(by: st)
            let end = lastStart.partialValue.addingReportingOverflow(w)
            out.append(
                .init(
                    range: .init(
                        start.overflow ? total : min(total, start.partialValue),
                        min(total, lastStart.overflow || end.overflow ? total : end.partialValue)), maximum: maximum,
                    mean: sum / Double(count), firstWindow: i, lastWindow: last))
            i = last + 1
        }
        return out
    }
    public static func hilbertXY(order: Int, distance: Int) -> (x: Int, y: Int) {
        let side = 1 << min(9, max(1, order))
        var x = 0
        var y = 0
        var t = min(side * side - 1, max(0, distance))
        var s = 1
        while s < side {
            let rx = 1 & (t / 2)
            let ry = 1 & (t ^ rx)
            if ry == 0 {
                if rx == 1 {
                    x = s - 1 - x
                    y = s - 1 - y
                }
                swap(&x, &y)
            }
            x += s * rx
            y += s * ry
            t /= 4
            s *= 2
        }
        return (x, y)
    }
    public static func hilbertDistance(order: Int, x: Int, y: Int) -> Int {
        let side = 1 << min(9, max(1, order))
        var x = min(side - 1, max(0, x))
        var y = min(side - 1, max(0, y))
        var distance = 0
        var s = side / 2
        while s >= 1 {
            let rx = (x & s) > 0 ? 1 : 0
            let ry = (y & s) > 0 ? 1 : 0
            distance += s * s * ((3 * rx) ^ ry)
            if ry == 0 {
                if rx == 1 {
                    x = side - 1 - x
                    y = side - 1 - y
                }
                swap(&x, &y)
            }
            s /= 2
        }
        return distance
    }
    public static func parseHexPattern(_ text: String) -> [Int]? {
        let cleaned = text.replacingOccurrences(of: "0x", with: "", options: .caseInsensitive).replacingOccurrences(
            of: "\\x", with: "", options: .caseInsensitive
        ).filter { !$0.isWhitespace && $0 != "," }
        let chars = Array(cleaned.utf8)
        guard !chars.isEmpty, chars.count % 2 == 0 else { return nil }
        var out: [Int] = []
        for i in stride(from: 0, to: chars.count, by: 2) {
            if chars[i] == 63 && chars[i + 1] == 63 {
                out.append(-1)
            } else {
                guard let a = hexDigit(chars[i]), let b = hexDigit(chars[i + 1]) else { return nil }
                out.append(a * 16 + b)
            }
        }
        return out
    }
    static func hexDigit(_ byte: UInt8) -> Int? {
        if byte >= 48 && byte <= 57 { return Int(byte - 48) }
        let b = byte | 32
        return b >= 97 && b <= 102 ? Int(b - 87) : nil
    }
    public static func search(
        _ data: UIBinaryBuffer, pattern: [Int], from: Int = 0, to: Int? = nil, maximum: Int = 10_000,
        ignoreASCIICase: Bool = false
    ) -> [Int] {
        guard !pattern.isEmpty, pattern.allSatisfy({ $0 == -1 || (0...255).contains($0) }), maximum > 0,
            pattern.count <= data.count
        else { return [] }
        let a = max(0, from)
        let end = min(data.count, max(0, to ?? data.count)) - pattern.count
        guard a <= end else { return [] }
        func fold(_ v: Int) -> Int { ignoreASCIICase && v >= 65 && v <= 90 ? v + 32 : v }
        return data.withBytes { b in
            var result: [Int] = []
            var o = a
            while o <= end && result.count < maximum {
                var match = true
                for j in pattern.indices where pattern[j] >= 0 {
                    if fold(Int(b[o + j])) != fold(pattern[j]) {
                        match = false
                        break
                    }
                }
                if match { result.append(o) }
                o += 1
            }
            return result
        }
    }
    public static func findStrings(
        _ data: UIBinaryBuffer, minimum: Int = 4, encodings: [StringEncoding] = [.ascii, .utf16le], start: Int = 0,
        end: Int? = nil, maximum: Int = 100_000, maximumLength: Int = 256
    ) -> [FoundString] {
        guard maximum > 0, maximumLength >= 0 else { return [] }
        let r = UIByteRange(start, end ?? data.count).clipped(to: data.count)
        let minimum = max(1, minimum)
        return data.withBytes { b in
            var ascii: [FoundString] = []
            var wide: [FoundString] = []
            func okay(_ v: UInt8) -> Bool { printable(v) || v == 9 }
            func text(_ start: Int, _ count: Int, _ step: Int) -> String {
                String(bytes: (0..<min(count, maximumLength)).map { b[start + $0 * step] }, encoding: .ascii) ?? ""
            }
            if encodings.contains(.ascii) {
                var run: Int?
                for i in r.start...r.end {
                    if ascii.count >= maximum { break }
                    if i < r.end, okay(b[i]) {
                        if run == nil { run = i }
                        continue
                    }
                    if let run, i - run >= minimum {
                        ascii.append(.init(offset: run, length: i - run, text: text(run, i - run, 1), encoding: .ascii))
                    }
                    run = nil
                }
            }
            if encodings.contains(.utf16le) {
                for phase in 0...1 {
                    var run: Int?
                    var i = r.start + phase
                    while i + 1 <= r.end && wide.count < maximum {
                        if i + 1 < r.end, okay(b[i]), b[i + 1] == 0 {
                            if run == nil { run = i }
                            i += 2
                            continue
                        }
                        if let run, (i - run) / 2 >= minimum {
                            wide.append(
                                .init(
                                    offset: run, length: i - run, text: text(run, (i - run) / 2, 2), encoding: .utf16le)
                            )
                        }
                        run = nil
                        i += 2
                    }
                    if let run, (i - run) / 2 >= minimum, wide.count < maximum {
                        wide.append(
                            .init(offset: run, length: i - run, text: text(run, (i - run) / 2, 2), encoding: .utf16le))
                    }
                }
            }
            return Array(
                (ascii + wide).enumerated().sorted {
                    $0.element.offset == $1.element.offset
                        ? $0.offset < $1.offset : $0.element.offset < $1.element.offset
                }.prefix(maximum).map(\.element))
        }
    }
    public static func parseOffset(_ text: String, size: Int, cursor: Int = 0, sections: [UIBinarySection] = []) -> Int?
    {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "_", with: "")
        guard
            s.range(
                of: "^([+-]?)\\s*(#[0-9]+|0x[0-9a-f]+|[0-9a-f]+h|[0-9a-f]+)$",
                options: [.regularExpression, .caseInsensitive]) != nil
        else { return nil }
        let relative = s.first == "+" || s.first == "-"
        var body = relative ? String(s.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines) : s
        let radix = body.hasPrefix("#") ? 10 : 16
        if radix == 10 {
            body.removeFirst()
        } else {
            if body.lowercased().hasPrefix("0x") { body = String(body.dropFirst(2)) }
            if body.lowercased().hasSuffix("h") { body.removeLast() }
        }
        guard let number = UInt64(body, radix: radix), number <= UInt64(Int.max) else { return nil }
        let value: Int
        if relative {
            let result =
                s.first == "-"
                ? cursor.subtractingReportingOverflow(Int(number)) : cursor.addingReportingOverflow(Int(number))
            guard !result.overflow else { return nil }
            value = result.partialValue
        } else if number >= UInt64(max(0, size)),
            let section = sections.first(where: {
                guard let address = $0.virtualAddress else { return false }
                return number >= address && number - address < UInt64(max(0, $0.size))
            }), let address = section.virtualAddress
        {
            let result = section.offset.addingReportingOverflow(Int(number - address))
            guard !result.overflow else { return nil }
            value = result.partialValue
        } else {
            value = Int(number)
        }
        return value >= 0 && value < max(1, size) ? value : nil
    }
    public static func varint(_ data: UIBinaryBuffer, at offset: Int) -> (value: UIBinaryUnsigned, length: Int)? {
        guard offset >= 0, offset < data.count else { return nil }
        return data.withBytes { b in
            var low: UInt64 = 0
            var high: UInt64 = 0
            for i in 0..<min(10, data.count - offset) {
                let value = UInt64(b[offset + i] & 127)
                if i < 9 {
                    low |= value << (7 * i)
                } else {
                    low |= (value & 1) << 63
                    high |= value >> 1
                }
                if b[offset + i] & 128 == 0 { return (UIBinaryUnsigned(high: high, low: low), i + 1) }
            }
            return nil
        }
    }
    public static func decode(_ data: UIBinaryBuffer, at offset: Int, littleEndian: Bool = true) -> Decoded {
        func unsigned(_ width: Int) -> UInt64? {
            guard offset >= 0, offset <= data.count - width else { return nil }
            return data.withBytes { b in
                var value: UInt64 = 0
                for i in 0..<width { value |= UInt64(b[offset + i]) << (8 * (littleEndian ? i : width - 1 - i)) }
                return value
            }
        }
        let a = unsigned(1).map(UInt8.init)
        let b = unsigned(2).map(UInt16.init)
        let c = unsigned(4).map(UInt32.init)
        let d = unsigned(8)
        let signed = d.map { Int64(bitPattern: $0) }
        let v = varint(data, at: offset)
        return .init(
            u8: a, i8: a.map { Int8(bitPattern: $0) }, u16: b, i16: b.map { Int16(bitPattern: $0) }, u32: c,
            i32: c.map { Int32(bitPattern: $0) }, u64: d, i64: signed, f32: c.map { Float(bitPattern: $0) },
            f64: d.map { Double(bitPattern: $0) }, unix32: c.flatMap { utc(seconds: Int64($0)) },
            unix64: signed.flatMap { utc(seconds: $0) }, varint: v?.value, varintLength: v?.length,
            binary: a.map { String(repeating: "0", count: 8 - String($0, radix: 2).count) + String($0, radix: 2) })
    }
    /// Proleptic Gregorian UTC with the source JS Date range, including six-digit
    /// extended years. No system wall clock/calendar/locale is consulted.
    public static func utc(seconds: Int64) -> String? {
        guard abs(Double(seconds) * 1000) <= 8.64e15 else { return nil }
        let days = Int(seconds >= 0 ? seconds / 86400 : (seconds - 86399) / 86400)
        let rem = Int(seconds - Int64(days) * 86400)
        let z = days + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        var year = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let day = doy - (153 * mp + 2) / 5 + 1
        let month = mp + (mp < 10 ? 3 : -9)
        year += month <= 2 ? 1 : 0
        let y =
            (0...9999).contains(year)
            ? String(format: "%04d", year) : (year < 0 ? "-" : "+") + String(format: "%06d", abs(year))
        return y + String(format: "-%02d-%02d %02d:%02d:%02d UTC", month, day, rem / 3600, (rem % 3600) / 60, rem % 60)
    }
    public static func floatText(_ value: Double?, single: Bool = false) -> String {
        guard let value else { return "—" }
        if value.isNaN { return "NaN" }
        if !value.isFinite { return value > 0 ? "+Infinity" : "-Infinity" }
        if value == 0, value.sign == .minus { return "-0" }
        var number = value
        // Source rounds exactf32 values to9 significant decimal digits before
        // the shortest Number string; other finite doubles roundtrip at17.
        if value != 0, value == Double(Float(value)),
            var decimal = Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX"))
        {
            // Decimal(Double) may sit below an exact decimal midpoint (513/512
            // was rounded down). Parse the round-trip text to preserve that tie.
            var rounded = Decimal()
            let scale = 8 - Int(floor(log10(abs(value))))
            NSDecimalRound(&rounded, &decimal, scale, .plain)
            number = NSDecimalNumber(decimal: rounded).doubleValue
        }
        return numberString(number)
    }
    static func numberString(_ value: Double) -> String {
        var text = String(value)
        if text.hasSuffix(".0") { text = String(text.dropLast(2)) }
        let parts = text.lowercased().split(separator: "e", omittingEmptySubsequences: false)
        guard parts.count == 2, let exponent = Int(parts[1]) else { return text }
        var mantissa = String(parts[0])
        if mantissa.hasSuffix(".0") { mantissa = String(mantissa.dropLast(2)) }
        let absolute = abs(value)
        if absolute >= 1e-6 && absolute < 1e21 {
            let sign = mantissa.hasPrefix("-") ? "-" : ""
            let unsigned = mantissa.hasPrefix("-") ? String(mantissa.dropFirst()) : mantissa
            let decimal =
                unsigned.firstIndex(of: ".").map { unsigned.distance(from: unsigned.startIndex, to: $0) }
                ?? unsigned.count
            let digits = unsigned.replacingOccurrences(of: ".", with: "")
            let position = decimal + exponent
            if position <= 0 { return sign + "0." + String(repeating: "0", count: -position) + digits }
            if position >= digits.count {
                return sign + digits + String(repeating: "0", count: position - digits.count)
            }
            let at = digits.index(digits.startIndex, offsetBy: position)
            return sign + String(digits[..<at]) + "." + String(digits[at...])
        }
        return mantissa + "e" + (exponent >= 0 ? "+" : "") + String(exponent)
    }
    public static func ticks(length: Int, maximum: Int) -> [Int] {
        guard length > 0 else { return [0] }
        let exponent = max(4, Int(ceil(log2(Double(length) / Double(max(1, maximum))))))
        let step = 1 << min(62, exponent)
        var result: [Int] = []
        var o = 0
        while o < length {
            result.append(o)
            let next = o.addingReportingOverflow(step)
            if next.overflow { break }
            o = next.partialValue
        }
        return result
    }
    public static func byteCount(_ count: Int) -> String {
        let n = Double(max(0, count))
        if n < 1000 { return "\(max(0,count)) B" }
        if n < 1e6 { return String(format: "%.0f KB", n / 1000) }
        if n < 1e9 { return String(format: "%.1f MB", n / 1e6) }
        return String(format: "%.1f GB", n / 1e9)
    }
    public static func format(_ bytes: Data, as format: CopyFormat, name: String = "data") -> String {
        let b = [UInt8](bytes)
        if format == .base64 { return bytes.base64EncodedString() }
        if format == .text { return String(bytes: b.map { printable($0) ? $0 : 46 }, encoding: .ascii) ?? "" }
        if format == .c {
            let lines = stride(from: 0, to: b.count, by: 12).map { i in
                "  " + b[i..<min(b.count, i + 12)].map { "0x" + hexBytes[Int($0)].lowercased() }.joined(separator: ", ")
            }
            return "unsigned char \(name)[\(b.count)] = {\n" + lines.joined(separator: ",\n") + "\n};"
        }
        return stride(from: 0, to: b.count, by: 16).map { i in
            b[i..<min(b.count, i + 16)].map { hexBytes[Int($0)] }.joined(separator: " ")
        }.joined(separator: "\n")
    }
}

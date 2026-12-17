import Foundation

/// Pure document preparation. The platform provider must independently disable
/// scripts, navigation, popups and persistent storage. Sanitization removes
/// blocked active markup; CSP and provider policy remain the security boundary.
public enum UIAICanvasPreview {
    public struct Theme: Sendable, Equatable {
        public let dark: Bool
        public let background, card, raised, text, muted, line, accent, primary, onPrimary, success, danger: Ink
        public init(dark: Bool = true, resolveInk: (Ink) -> Ink = { $0 }) {
            self.dark = dark
            func resolve(_ ink: Ink) -> Ink {
                let c = resolveInk(ink)
                func channel(_ x: Double) -> Double { x.isFinite ? min(1, max(0, x)) : 0 }
                return Ink(channel(c.r), channel(c.g), channel(c.b), channel(c.a))
            }
            background = resolve(.background)
            card = resolve(.panel)
            raised = resolve(.raised)
            text = resolve(.text)
            muted = resolve(.muted)
            line = resolve(.line)
            accent = resolve(.accent)
            primary = resolve(.text)
            onPrimary = resolve(.onPrimary)
            success = resolve(.success)
            danger = resolve(.danger)
        }
        public var fingerprint: UInt64 {
            var f = UIContentFingerprint("ai.canvas.preview.theme")
            f.append(dark ? "dark" : "light")
            for color in [background, card, raised, text, muted, line, accent, primary, onPrimary, success, danger] {
                for v in [color.r, color.g, color.b, color.a] { f.append(String(v)) }
            }
            return f.value
        }
        public var css: String {
            func rgba(_ c: Ink) -> String {
                "rgba(\(Int((c.r*255).rounded())),\(Int((c.g*255).rounded())),\(Int((c.b*255).rounded())),\(c.a))"
            }
            return
                ":root{--bg:\(rgba(background));--card:\(rgba(card));--muted:\(rgba(raised));--fg:\(rgba(text));--fg2:\(rgba(muted));--fg3:\(rgba(muted));--line:\(rgba(line));--line2:\(rgba(line));--accent:\(rgba(accent));--primary:\(rgba(primary));--on-primary:\(rgba(onPrimary));--ok:\(rgba(success));--bad:\(rgba(danger));--r-md:8px;--r-lg:14px;--font:-apple-system,BlinkMacSystemFont,'Helvetica Neue',sans-serif;--mono:ui-monospace,Menlo,monospace;--shadow:0 6px 24px rgba(0,0,0,.12);color-scheme:\(dark ? "dark":"light")}"
        }
    }
    public struct Document: Sendable, Equatable {
        public let generation: UInt64, title: String, html: String, sanitizedHTML: String, csp: String,
            allowRemote: Bool, diagnostics: [String]
        public var frame: Rect
        public init(
            generation: UInt64, title: String, html: String, in frame: Rect, theme: Theme = .init(),
            allowRemote: Bool = false, googleFonts: [URL] = []
        ) {
            self.generation = generation
            self.title = title
            self.frame = frame
            self.allowRemote = allowRemote
            let fonts = googleFonts.filter {
                $0.scheme?.lowercased() == "https" && $0.host?.lowercased() == "fonts.googleapis.com" && $0.user == nil
                    && $0.password == nil && ($0.port == nil || $0.port == 443)
            }
            csp =
                "default-src 'none'; script-src 'none'; style-src 'unsafe-inline'"
                + (fonts.isEmpty ? "" : " https://fonts.googleapis.com") + "; "
                + (fonts.isEmpty ? "" : "font-src https://fonts.gstatic.com; ") + "img-src data: blob:"
                + (allowRemote ? " https:" : "")
                + "; form-action 'none'; base-uri 'none'; object-src 'none'; connect-src 'none'"
            let sanitized = UIAICanvasPreview.sanitize(html)
            sanitizedHTML = sanitized.html
            diagnostics = sanitized.diagnostics
            let fontTags = fonts.map { "<link rel=\"stylesheet\" href=\"\(Self.attribute($0.absoluteString))\">" }
                .joined()
            self.html =
                "<!doctype html><html><head><meta http-equiv=\"Content-Security-Policy\" content=\"\(Self.attribute(csp))\"><meta charset=\"utf-8\"><base target=\"_blank\">\(fontTags)<style>\(theme.css)html,body{margin:0;background:transparent}body{box-sizing:border-box;min-height:100vh;display:flex;align-items:center;justify-content:center;padding:24px 12px;font:14px/1.5 var(--font);color:var(--fg)}@media(max-width:420px){body{padding:12px 8px}}</style></head><body>\(sanitized.html)</body></html>"
        }
        static func attribute(_ value: String) -> String {
            value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
                .replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }
    }
    public struct Sanitized: Sendable, Equatable { public let html: String, diagnostics: [String] }
    /// Removes active markup. The platform provider must still disable scripts, even for malformed HTML or SVG.
    public static func sanitize(_ html: String) -> Sanitized {
        let bytes = Array(html.utf8)
        var out: [UInt8] = []
        var i = 0
        var removedTags = 0
        var removedAttributes = 0
        let blocked: Set<String> = ["script", "noscript", "iframe", "frame", "object", "embed", "base", "meta", "link"]
        let subtree: Set<String> = ["script", "noscript", "iframe", "object"]
        func space(_ byte: UInt8) -> Bool { byte == 9 || byte == 10 || byte == 12 || byte == 13 || byte == 32 }
        func nameByte(_ byte: UInt8) -> Bool {
            (65...90).contains(byte) || (97...122).contains(byte) || (48...57).contains(byte) || byte == 45
                || byte == 58 || byte == 95
        }
        func lower(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self).lowercased() }
        func endTag(_ start: Int) -> Int {
            var k = start
            var quote: UInt8?
            while k < bytes.count {
                let b = bytes[k]
                if let q = quote {
                    if b == q { quote = nil }
                } else if b == 34 || b == 39 {
                    quote = b
                } else if b == 62 {
                    return k + 1
                }
                k += 1
            }
            return bytes.count
        }
        func begins(_ text: String, _ position: Int) -> Bool {
            let target = Array(text.utf8)
            guard position + target.count <= bytes.count else { return false }
            return bytes[position..<(position + target.count)].elementsEqual(target)
        }
        while i < bytes.count {
            guard bytes[i] == 60 else {
                out.append(bytes[i])
                i += 1
                continue
            }
            if begins("<!--", i) {
                var end = i + 4
                while end + 2 < bytes.count && !begins("-->", end) { end += 1 }
                let limit = min(bytes.count, end + 3)
                out.append(contentsOf: bytes[i..<limit])
                i = limit
                continue
            }
            var k = i + 1
            var closing = false
            if k < bytes.count, bytes[k] == 47 {
                closing = true
                k += 1
            }
            let nameStart = k
            while k < bytes.count && nameByte(bytes[k]) { k += 1 }
            guard k > nameStart else {
                out.append(bytes[i])
                i += 1
                continue
            }
            let name = lower(nameStart..<k)
            let end = endTag(k)
            if blocked.contains(name) {
                removedTags += 1
                i = end
                if !closing, subtree.contains(name) {
                    while i < bytes.count {
                        guard bytes[i] == 60, i + 2 < bytes.count, bytes[i + 1] == 47 else {
                            i += 1
                            continue
                        }
                        var n = i + 2
                        while n < bytes.count && nameByte(bytes[n]) { n += 1 }
                        if lower((i + 2)..<n) == name {
                            i = endTag(n)
                            break
                        }
                        i += 1
                    }
                }
                continue
            }
            if closing {
                out.append(contentsOf: bytes[i..<end])
                i = end
                continue
            }
            out.append(contentsOf: bytes[i..<k])
            while k < end {
                while k < end && space(bytes[k]) { k += 1 }
                if k >= end { break }
                if bytes[k] == 62 {
                    out.append(62)
                    k += 1
                    break
                }
                if bytes[k] == 47, k + 1 < end, bytes[k + 1] == 62 {
                    out.append(contentsOf: [47, 62])
                    k += 2
                    break
                }
                let start = k
                while k < end && !space(bytes[k]) && bytes[k] != 61 && bytes[k] != 62 && bytes[k] != 47 { k += 1 }
                guard k > start else {
                    k += 1
                    continue
                }
                let attr = lower(start..<k)
                while k < end && space(bytes[k]) { k += 1 }
                var value = ""
                if k < end, bytes[k] == 61 {
                    k += 1
                    while k < end && space(bytes[k]) { k += 1 }
                    if k < end, bytes[k] == 34 || bytes[k] == 39 {
                        let q = bytes[k]
                        k += 1
                        let v = k
                        while k < end && bytes[k] != q { k += 1 }
                        value = String(decoding: bytes[v..<k], as: UTF8.self)
                        if k < end { k += 1 }
                    } else {
                        let v = k
                        while k < end && !space(bytes[k]) && bytes[k] != 62 { k += 1 }
                        value = String(decoding: bytes[v..<k], as: UTF8.self)
                    }
                }
                let urlAttrs: Set<String> = ["href", "src", "action", "formaction", "xlink:href"]
                let decoded = decodeEntities(value).unicodeScalars.filter { $0.value > 32 && $0.value != 127 }.map {
                    String($0)
                }.joined().lowercased()
                if attr.hasPrefix("on") || (urlAttrs.contains(attr) && decoded.hasPrefix("javascript:")) {
                    removedAttributes += 1
                } else {
                    out.append(32)
                    out.append(contentsOf: bytes[start..<k])
                }
            }
            i = end
            // HTML raw-text and escapable raw-text elements preserve their
            // literal payload. A '<script>' CSS string is not a DOM element.
            if ["style", "textarea", "title"].contains(name) {
                let rawStart = i
                while i < bytes.count {
                    if bytes[i] == 60, i + 2 < bytes.count, bytes[i + 1] == 47 {
                        var n = i + 2
                        while n < bytes.count && nameByte(bytes[n]) { n += 1 }
                        if lower((i + 2)..<n) == name { break }
                    }
                    i += 1
                }
                out.append(contentsOf: bytes[rawStart..<i])
            }
        }
        var diagnostics: [String] = []
        if removedTags > 0 { diagnostics.append("Removed \(removedTags) active HTML elements") }
        if removedAttributes > 0 { diagnostics.append("Removed \(removedAttributes) active HTML attributes") }
        return .init(html: String(decoding: out, as: UTF8.self), diagnostics: diagnostics)
    }
    static func decodeEntities(_ text: String) -> String {
        let chars = Array(text)
        let named: [String: String] = [
            "colon": ":", "Tab": "\t", "NewLine": "\n", "amp": "&", "quot": "\"", "apos": "'", "lt": "<", "gt": ">",
        ]
        var out = ""
        var i = 0
        let replacements: [UInt32: UInt32] = [
            0x80: 0x20AC, 0x82: 0x201A, 0x83: 0x0192, 0x84: 0x201E, 0x85: 0x2026, 0x86: 0x2020, 0x87: 0x2021,
            0x88: 0x02C6, 0x89: 0x2030, 0x8A: 0x0160, 0x8B: 0x2039, 0x8C: 0x0152, 0x8E: 0x017D, 0x91: 0x2018,
            0x92: 0x2019, 0x93: 0x201C, 0x94: 0x201D, 0x95: 0x2022, 0x96: 0x2013, 0x97: 0x2014, 0x98: 0x02DC,
            0x99: 0x2122, 0x9A: 0x0161, 0x9B: 0x203A, 0x9C: 0x0153, 0x9E: 0x017E, 0x9F: 0x0178,
        ]
        func digit(_ char: Character, hex: Bool) -> Bool {
            guard let value = char.asciiValue else { return false }
            return (48...57).contains(value) || hex && ((65...70).contains(value) || (97...102).contains(value))
        }
        while i < chars.count {
            guard chars[i] == "&" else {
                out.append(chars[i])
                i += 1
                continue
            }
            if i + 1 < chars.count, chars[i + 1] == "#" {
                var end = i + 2
                let hex = end < chars.count && (chars[end] == "x" || chars[end] == "X")
                if hex { end += 1 }
                let start = end
                while end < chars.count && digit(chars[end], hex: hex) { end += 1 }
                if end > start {
                    // Numeric references consume their maximal digit run. HTML
                    // accepts the missing semicolon; overflowing, zero and
                    // surrogate scalar references become U+FFFD.
                    let raw = UInt32(String(chars[start..<end]), radix: hex ? 16 : 10) ?? 0xFFFD
                    let value =
                        raw == 0 || raw > 0x10FFFF || (0xD800...0xDFFF).contains(raw)
                        ? 0xFFFD : (replacements[raw] ?? raw)
                    out.append(Character(UnicodeScalar(value)!))
                    i = end + (end < chars.count && chars[end] == ";" ? 1 : 0)
                    continue
                }
            }
            var end = i + 1
            while end < chars.count && end - i <= 16 && chars[end] != ";" && !chars[end].isWhitespace { end += 1 }
            guard end < chars.count, chars[end] == ";" else {
                out.append(chars[i])
                i += 1
                continue
            }
            let code = String(chars[(i + 1)..<end])
            let value = named[code]
            if let value {
                out += value
                i = end + 1
            } else {
                out.append(chars[i])
                i += 1
            }
        }
        return out
    }
}

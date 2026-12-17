import Foundation

/// The editor's inert HTML boundary. This parser never loads URLs, creates a
/// WebView or asks AppKit to import HTML (which can load external resources).
public enum UIRichTextHTML {
    private static let allowed: Set<String> = [
        "p", "h2", "h3", "ul", "ol", "li", "b", "strong", "i", "em", "u", "s", "code", "pre", "blockquote", "a", "br",
    ]
    private static let aliases = [
        "strike": "s", "del": "s", "ins": "u", "div": "p", "h1": "h2", "h4": "h3", "h5": "h3", "h6": "h3",
    ]
    private static let dropped: Set<String> = [
        "script", "style", "template", "noscript", "iframe", "frame", "frameset", "object", "embed", "svg", "math",
        "textarea", "select", "option", "title", "head", "meta", "link", "xmp", "noembed", "noframes", "plaintext",
    ]
    private static let voids: Set<String> = [
        "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "param", "source", "track", "wbr",
        "frame",
    ]
    indirect enum Node: Equatable, Sendable {
        case text(String)
        case element(String, String?, [Node])
    }
    private final class Element {
        let tag: String, href: String?
        var children: [Node] = []
        init(_ tag: String, _ href: String? = nil) {
            self.tag = tag
            self.href = href
        }
    }
    public static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }
    private static func escapeText(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\u{a0}", with: "&nbsp;")
    }
    /// Text links accept relative URLs and http(s), mailto or tel only. Control
    /// characters inside a scheme are removed before checking, as in safeUrl.
    public static func safeHref(_ value: String?) -> String? {
        guard let raw = value else { return nil }
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }
        let probe = String(
            value.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) && $0.value != 0x7f })
        if let colon = probe.firstIndex(of: ":") {
            let prefix = String(probe[..<colon]).lowercased()
            // A colon after a path/query/hash belongs to the relative URL.
            if !prefix.contains("/"), !prefix.contains("?"), !prefix.contains("#"),
                !["http", "https", "mailto", "tel"].contains(prefix)
            {
                return nil
            }
        }
        return value
    }
    public static func richTextHref(_ value: String) -> String {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let first = value.first, "/#?.".contains(first) { return value }
        if value.range(of: "^[a-z][a-z0-9+.-]*:", options: [.regularExpression, .caseInsensitive]) != nil,
            safeHref(value) != nil
        {
            return value
        }
        return "https://" + value
    }
    public static func sanitize(_ html: String) -> String { serialize(parse(html)) }
    static func serialize(_ nodes: [Node]) -> String {
        nodes.map { node in
            switch node {
            case .text(let text): return escapeText(text)
            case .element(let tag, let href, let children):
                return "<" + tag + (href.map { " href=\"" + escape($0) + "\"" } ?? "") + ">"
                    + (tag == "br" ? "" : serialize(children) + "</" + tag + ">")
            }
        }.joined()
    }
    private static func decode(_ value: String) -> String {
        let entities = [
            "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{a0}", "rsquo": "’", "lsquo": "‘",
            "rdquo": "”", "ldquo": "“", "ndash": "–", "mdash": "—", "hellip": "…", "copy": "©",
        ]
        guard let regex = try? NSRegularExpression(pattern: "&(#x[0-9a-fA-F]+|#[0-9]+|[a-zA-Z]+);") else {
            return value
        }
        let output = NSMutableString(string: value)
        for match in regex.matches(in: value, range: NSRange(location: 0, length: value.utf16.count)).reversed() {
            let token = (value as NSString).substring(with: match.range(at: 1))
            var replacement = entities[token]
            if token.hasPrefix("#") {
                let hex = token.lowercased().hasPrefix("#x")
                let number = UInt32(token.dropFirst(hex ? 2 : 1), radix: hex ? 16 : 10)
                if let number, let scalar = UnicodeScalar(number) { replacement = String(scalar) }
            }
            if let replacement { output.replaceCharacters(in: match.range, with: replacement) }
        }
        return output as String
    }
    static func parse(_ html: String) -> [Node] {
        let root = Element("")
        let source = html as NSString
        var stack = [root]
        var index = 0
        var drop: [String] = []
        func finish() {
            guard stack.count > 1 else { return }
            let item = stack.removeLast()
            if item.tag == "!" {
                stack[stack.count - 1].children += item.children
            } else {
                stack[stack.count - 1].children.append(.element(item.tag, item.href, item.children))
            }
        }
        while index < source.length {
            if source.character(at: index) != 60 {
                let start = index
                while index < source.length, source.character(at: index) != 60 { index += 1 }
                if drop.isEmpty {
                    stack[stack.count - 1].children.append(
                        .text(decode(source.substring(with: NSRange(location: start, length: index - start)))))
                }
                continue
            }
            if source.substring(with: NSRange(location: index, length: min(4, source.length - index))) == "<!--" {
                let rest = source.range(
                    of: "-->", range: NSRange(location: index + 4, length: source.length - index - 4))
                index = rest.location == NSNotFound ? source.length : rest.location + 3
                continue
            }
            let start = index
            index += 1
            var quote: UInt16 = 0
            while index < source.length {
                let c = source.character(at: index)
                if quote != 0 {
                    if c == quote { quote = 0 }
                } else if c == 34 || c == 39 {
                    quote = c
                } else if c == 62 {
                    break
                }
                index += 1
            }
            guard index < source.length else {
                if drop.isEmpty { stack[stack.count - 1].children.append(.text(source.substring(from: start))) }
                break
            }
            let token = source.substring(with: NSRange(location: start + 1, length: index - start - 1))
            index += 1
            let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
            let closing = trimmed.hasPrefix("/")
            let body = closing ? String(trimmed.dropFirst()).trimmingCharacters(in: .whitespacesAndNewlines) : trimmed
            let raw = String(body.prefix { $0.isASCII && ($0.isLetter || $0.isNumber) }).lowercased()
            guard !raw.isEmpty else { continue }
            if !drop.isEmpty {
                if closing, drop.last == raw {
                    drop.removeLast()
                } else if !closing, dropped.contains(raw), !voids.contains(raw) {
                    drop.append(raw)
                }
                continue
            }
            if dropped.contains(raw) {
                if !closing, !voids.contains(raw) {
                    if ["script", "style", "textarea", "title", "xmp", "iframe", "noembed", "noframes", "plaintext"]
                        .contains(raw)
                    {
                        let close = source.range(
                            of: "</" + raw, options: .caseInsensitive,
                            range: NSRange(location: index, length: source.length - index))
                        if close.location == NSNotFound {
                            index = source.length
                        } else {
                            let end = source.range(
                                of: ">",
                                range: NSRange(location: close.location, length: source.length - close.location))
                            index = end.location == NSNotFound ? source.length : end.location + 1
                        }
                    } else {
                        drop.append(raw)
                    }
                }
                continue
            }
            let tag = aliases[raw] ?? raw
            if closing {
                if let at = stack.lastIndex(where: { $0.tag == tag }), at > 0 { while stack.count > at { finish() } }
                continue
            }
            // HTML's common optional paragraph/list end tags.
            if tag == "p" || tag == "li", stack.last?.tag == tag { finish() }
            if ["p", "h2", "h3", "ul", "ol", "blockquote", "pre"].contains(tag), stack.last?.tag == "p" { finish() }
            var href: String?
            if tag == "a",
                let regex = try? NSRegularExpression(
                    pattern: "(?:^|\\s)href\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))", options: .caseInsensitive),
                let match = regex.firstMatch(in: body, range: NSRange(location: 0, length: body.utf16.count))
            {
                for group in 1...3 where match.range(at: group).location != NSNotFound {
                    href = safeHref(decode((body as NSString).substring(with: match.range(at: group))))
                    break
                }
            }
            let keep = allowed.contains(tag) && (tag != "a" || href != nil)
            if tag == "br" {
                stack[stack.count - 1].children.append(.element("br", nil, []))
                continue
            }
            if voids.contains(raw) { continue }
            if stack.count > 65 {
                stack.append(Element("!"))
                continue
            }
            stack.append(Element(keep ? tag : "!", href))
            if trimmed.hasSuffix("/") { finish() }
        }
        while stack.count > 1 { finish() }
        return root.children
    }
}

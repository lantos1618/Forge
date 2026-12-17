import Foundation

/// Ordered, lossless scalar text for a viewer. Input is data, never executable content.
public struct UIJSONDocument: Sendable {
    public let tree: UIHierarchyDocument
    public init(_ text: String, maximumNodes: Int = 20_000, maximumDepth: Int = 64) throws {
        let data = Data(text.utf8)
        _ = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        let reader = JSONTreeReader(Array(data), maximumNodes: max(1, maximumNodes), maximumDepth: max(1, maximumDepth))
        tree = UIHierarchyDocument([try reader.node(id: "", label: "", path: "", depth: 0)])
    }
    public func state(collapsed: Set<String> = []) -> UIHierarchyState {
        UIHierarchyState(
            tree, expanded: Set(tree.entries.filter { $0.folder && !collapsed.contains($0.path ?? "") }.map(\.id)))
    }
    public static func keyPath(_ key: String, parent: String) -> String {
        let bytes = Array(key.utf8)
        func head(_ c: UInt8) -> Bool { c == 36 || c == 95 || (65...90).contains(c) || (97...122).contains(c) }
        if let first = bytes.first, head(first), bytes.dropFirst().allSatisfy({ head($0) || (48...57).contains($0) }) {
            return parent.isEmpty ? key : parent + "." + key
        }
        return parent + "[" + quoted(key) + "]"
    }
    public static func quoted(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(text)) ?? Data(), as: UTF8.self)
    }
}
private final class JSONTreeReader {
    let bytes: [UInt8], maximumNodes, maximumDepth: Int
    var offset = 0, count = 0
    init(_ bytes: [UInt8], maximumNodes: Int, maximumDepth: Int) {
        self.bytes = bytes
        self.maximumNodes = maximumNodes
        self.maximumDepth = maximumDepth
    }
    func whitespace() { while offset < bytes.count, [9, 10, 13, 32].contains(bytes[offset]) { offset += 1 } }
    func quoted() -> (value: String, raw: String) {
        let start = offset
        offset += 1
        while offset < bytes.count {
            if bytes[offset] == 92 {
                offset += 2
            } else if bytes[offset] == 34 {
                offset += 1
                break
            } else {
                offset += 1
            }
        }
        let data = Data(bytes[start..<min(offset, bytes.count)])
        return ((try? JSONDecoder().decode(String.self, from: data)) ?? "", String(decoding: data, as: UTF8.self))
    }
    func skip() {
        whitespace()
        guard offset < bytes.count else { return }
        if bytes[offset] == 34 {
            _ = quoted()
            return
        }
        if bytes[offset] == 123 || bytes[offset] == 91 {
            var depth = 0
            while offset < bytes.count {
                if bytes[offset] == 34 {
                    _ = quoted()
                    continue
                }
                if bytes[offset] == 123 || bytes[offset] == 91 { depth += 1 }
                if bytes[offset] == 125 || bytes[offset] == 93 {
                    depth -= 1
                    offset += 1
                    if depth == 0 { return }
                    continue
                }
                offset += 1
            }
        } else {
            while offset < bytes.count, ![44, 93, 125, 9, 10, 13, 32].contains(bytes[offset]) { offset += 1 }
        }
    }
    func node(id: String, label: String, path: String, depth: Int) throws -> UIHierarchyNode {
        whitespace()
        guard offset < bytes.count else { throw CocoaError(.coderReadCorrupt) }
        if count >= maximumNodes || depth >= maximumDepth {
            skip()
            return UIHierarchyNode(id, label, value: "[Truncated]", valueInk: .warning, path: path)
        }
        count += 1
        let first = bytes[offset]
        if first == 123 || first == 91 {
            let object = first == 123
            let end: UInt8 = object ? 125 : 93
            offset += 1
            whitespace()
            var children: [UIHierarchyNode] = []
            var positions: [String: Int] = [:]
            var index = 0
            while offset < bytes.count, bytes[offset] != end {
                if count >= maximumNodes {
                    children.append(
                        UIHierarchyNode(id + "~truncated", "…", value: "[Node limit]", valueInk: .warning, path: path))
                    while offset < bytes.count, bytes[offset] != end {
                        if bytes[offset] == 34 {
                            _ = quoted()
                        } else if bytes[offset] == 123 || bytes[offset] == 91 {
                            skip()
                        } else {
                            offset += 1
                        }
                    }
                    break
                }
                let key: String
                let name: String
                let nextPath: String
                if object {
                    let field = quoted()
                    key = field.value
                    name = UIJSONDocument.quoted(key)
                    whitespace()
                    offset += 1
                    nextPath = UIJSONDocument.keyPath(key, parent: path)
                } else {
                    key = String(index)
                    name = key
                    nextPath = path + "[\(index)]"
                }
                let child = try node(id: nextPath, label: name, path: nextPath, depth: depth + 1)
                if let previous = positions[key] {
                    children[previous] = child
                } else {
                    positions[key] = children.count
                    children.append(child)
                }
                index += 1
                whitespace()
                if offset < bytes.count, bytes[offset] == 44 {
                    offset += 1
                    whitespace()
                } else {
                    break
                }
            }
            offset += 1
            return UIHierarchyNode(
                id, label,
                detail: "\(children.count) "
                    + (object ? (children.count == 1 ? "key" : "keys") : (children.count == 1 ? "item" : "items")),
                children: children, value: object ? "{" : "[", closing: object ? "}" : "]", path: path)
        }
        if first == 34 { return UIHierarchyNode(id, label, value: quoted().raw, valueInk: .syntaxString, path: path) }
        let start = offset
        while offset < bytes.count, ![44, 93, 125, 9, 10, 13, 32].contains(bytes[offset]) { offset += 1 }
        let raw = String(decoding: bytes[start..<offset], as: UTF8.self)
        let ink: Ink = raw == "null" ? .muted : (raw == "true" || raw == "false" ? .accent : .syntaxNumber)
        return UIHierarchyNode(id, label, value: raw, valueInk: ink, path: path)
    }
}

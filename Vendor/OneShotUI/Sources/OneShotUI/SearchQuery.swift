import Foundation

/// Literal, accent-insensitive search shared by commands and settings. Every
/// word must match; word order and punctuation need not mirror a menu title.
public struct SearchQuery: Sendable {
    public let text: String
    private let terms: [String]
    public var isEmpty: Bool { terms.isEmpty }
    public init(_ text: String) {
        self.text = Self.fold(text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        terms = self.text.split(separator: " ").map(String.init)
    }
    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
    public func score(title: String, keywords: [String] = []) -> Int? {
        guard !isEmpty else { return 0 }
        let title = Self.fold(title)
        let metadata = keywords.map(Self.fold).joined(separator: " ")
        guard terms.allSatisfy({ title.contains($0) || metadata.contains($0) }) else { return nil }
        if title == text { return 0 }
        if title.hasPrefix(text) { return 1 }
        let words = title.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
        return terms.reduce(2) { score, term in
            score + (words.contains(where: { $0.hasPrefix(term) }) ? 1 : (title.contains(term) ? 3 : 6))
        }
    }
}

import Foundation

/// The link schemes accepted by shared text styling and application openers.
public enum UILinkTarget {
    public static func safeLink(_ value: String) -> String? {
        guard let url = URL(string: value), ["https", "http", "mailto"].contains(url.scheme?.lowercased() ?? "") else {
            return nil
        }
        return url.absoluteString
    }
}

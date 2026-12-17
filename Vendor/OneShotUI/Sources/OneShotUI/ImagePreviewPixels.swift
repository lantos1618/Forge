import Foundation

/// Decoded, orientation-corrected RGBA pixels. GPU upload requires no file I/O.
public struct ImagePreviewPixels: Sendable {
    public let bytes: Data
    public let width, height: Int
    public init(bytes: Data, width: Int, height: Int) {
        self.bytes = bytes
        self.width = width
        self.height = height
    }
}

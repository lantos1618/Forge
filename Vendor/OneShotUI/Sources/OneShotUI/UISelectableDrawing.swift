import Foundation

/// A drawing buffer that also records logical text and its visible selection geometry.
public protocol UISelectableDrawing: ControlDrawing {
    var textDocuments: [UISelectableDocument] { get set }
}

public struct UISelectableDrawingList<Action: UIControlAction>: UISelectableDrawing, Codable, Sendable {
    public var width, height: Double
    public var commands: [DrawCommand] = []
    public var hits: [ControlRegion<Action>] = []
    public var textDocuments: [UISelectableDocument] = []
    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

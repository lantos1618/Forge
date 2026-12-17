import AppKit
import OneShotUI

/// Native typing, IME, selection and editing commands over shared chip chrome.
@MainActor public final class NativeTagInput {
    public let input: NativeTextInput
    private weak var host: NSView?
    public private(set) var collection: UITagCollection
    public private(set) var status: String?
    public var changed: ((UITagCollection, String, String?) -> Void)?
    public var focusChanged: ((Bool) -> Void)?
    public var navigate: ((Bool) -> Void)?
    public init(in host: NSView, collection: UITagCollection) {
        self.host = host
        self.collection = collection
        input = NativeTextInput(
            in: host, id: "tags.input", label: "Add tag", placeholder: "Add tag")
        input.changed = { [weak self] in
            self?.status = nil
            self?.notify()
        }
        input.focusChanged = { [weak self] in self?.focusChanged?($0) }
        input.command = { [weak self] in self?.command($0) ?? false }
    }
    public func place(in rect: Rect, ink: Ink, hidden: Bool) {
        input.place(rect, font: 13, ink: ink, hidden: hidden)
    }
    public func focus() { input.focus() }
    public func reset(to collection: UITagCollection) {
        self.collection = collection
        input.synchronize("")
        status = nil
        notify()
    }
    public func remove(_ tag: String) {
        guard collection.remove(tag) else { return }
        status = nil
        notify()
        focus()
    }
    private func notify() { changed?(collection, input.text, status) }
    private func command(_ selector: Selector) -> Bool {
        if input.isComposing { return false }
        if selector == #selector(NSResponder.insertNewline(_:)) {
            switch collection.insert(input.text) {
            case .added:
                input.synchronize("")
                status = nil
            case .empty: status = nil
            case .duplicate: status = "That tag is already added."
            case .tooLong: status = "Use up to \(collection.maximumLength) characters on one line."
            case .full: status = "You can add up to \(collection.maximumCount) tags."
            }
            notify()
            return true
        }
        if selector == #selector(NSResponder.deleteBackward(_:)), input.text.isEmpty {
            collection.removeLast()
            status = nil
            notify()
            return true
        }
        if selector == #selector(NSResponder.insertTab(_:))
            || selector == #selector(NSResponder.insertBacktab(_:))
        {
            host?.window?.makeFirstResponder(host)
            navigate?(selector == #selector(NSResponder.insertBacktab(_:)))
            return true
        }
        if selector == #selector(NSResponder.cancelOperation(_:)) {
            host?.window?.makeFirstResponder(host)
            return true
        }
        return false
    }
}

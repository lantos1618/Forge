import Foundation

/// Component chrome strings, grouped by role and localizable through `Localizable.xcstrings`.
/// Adding a translation for a key to that catalog localizes every component that uses it. Fixture and sample content is data and stays in place.
public enum UIStrings {
    public enum Action {
        public static let back = String(localized: "Back", bundle: .module, comment: "Return to the previous step")
        public static let cancel = String(localized: "Cancel", bundle: .module, comment: "Dismiss without confirming")
        public static let clear = String(
            localized: "Clear", bundle: .module, comment: "Remove the current value or content")
        public static let close = String(localized: "Close", bundle: .module, comment: "Close a panel or overlay")
        public static let `continue` = String(
            localized: "Continue", bundle: .module, comment: "Advance to the next step")
        public static let copy = String(localized: "Copy", bundle: .module, comment: "Copy content to the clipboard")
        public static let deny = String(localized: "Deny", bundle: .module, comment: "Reject a pending approval")
        public static let approve = String(localized: "Approve", bundle: .module, comment: "Accept a pending approval")
        public static let done = String(localized: "Done", bundle: .module, comment: "Finish or confirm a step")
        public static let expandAll = String(
            localized: "Expand all", bundle: .module, comment: "Expand every collapsed group")
        public static let next = String(localized: "Next", bundle: .module, comment: "Go to the next item")
        public static let previous = String(localized: "Previous", bundle: .module, comment: "Go to the previous item")
        public static let reset = String(localized: "Reset", bundle: .module, comment: "Restore the default state")
        public static let retry = String(localized: "Retry", bundle: .module, comment: "Try a failed operation again")
        public static let selectAll = String(localized: "Select all", bundle: .module, comment: "Select every item")
        public static let send = String(localized: "Send", bundle: .module, comment: "Send a message")
        public static let startOver = String(
            localized: "Start over", bundle: .module, comment: "Restart a flow from the beginning")
        public static let stop = String(localized: "Stop", bundle: .module, comment: "Stop a running response")
        public static let today = String(
            localized: "Today", bundle: .module, comment: "Jump to, or mark, the current date")
        public static let undo = String(localized: "Undo", bundle: .module, comment: "Reverse the last change")
        public static let zoomIn = String(localized: "Zoom in", bundle: .module, comment: "Increase magnification")
        public static let zoomOut = String(localized: "Zoom out", bundle: .module, comment: "Decrease magnification")
    }
    public enum Status {
        public static let approved = String(localized: "Approved", bundle: .module, comment: "An approval was granted")
        public static let cancelled = String(
            localized: "Cancelled", bundle: .module, comment: "An operation was cancelled")
        public static let copied = String(localized: "Copied", bundle: .module, comment: "Clipboard copy succeeded")
        public static let copyFailed = String(
            localized: "Couldn’t copy", bundle: .module, comment: "Clipboard copy failed")
        public static let denied = String(localized: "Denied", bundle: .module, comment: "An approval was rejected")
        public static let done = String(
            localized: "status.done", defaultValue: "Done", bundle: .module, comment: "A step or task is complete")
        public static let failed = String(localized: "Failed", bundle: .module, comment: "An operation failed")
        public static let loadFailed = String(
            localized: "Couldn’t load results", bundle: .module, comment: "Loading results failed")
        public static let loading = String(localized: "Loading…", bundle: .module, comment: "Content is loading")
        public static let needsApproval = String(
            localized: "Needs approval", bundle: .module, comment: "An action waits for approval")
        public static let noData = String(
            localized: "No data", bundle: .module, comment: "A chart or cell has no value")
        public static let noMatches = String(
            localized: "No matches", bundle: .module, comment: "A search found nothing")
        public static let noResults = String(
            localized: "No results", bundle: .module, comment: "A query returned nothing")
        public static let notSent = String(localized: "Not sent", bundle: .module, comment: "A message failed to send")
        public static let readOnly = String(
            localized: "Read only", bundle: .module, comment: "The control cannot be edited")
        public static let saveFailed = String(localized: "Couldn’t save", bundle: .module, comment: "Saving failed")
        public static let saved = String(localized: "Saved", bundle: .module, comment: "Saving succeeded")
        public static let saving = String(localized: "Saving…", bundle: .module, comment: "Saving is in progress")
        public static let sending = String(localized: "Sending…", bundle: .module, comment: "Sending is in progress")
        public static let somethingWentWrong = String(
            localized: "Something went wrong", bundle: .module, comment: "Fallback for an empty error message")
        public static let stopped = String(localized: "Stopped", bundle: .module, comment: "A response was stopped")
        public static let thinking = String(localized: "Thinking…", bundle: .module, comment: "A model is reasoning")
        public static let toolFailed = String(
            localized: "Tool failed", bundle: .module, comment: "Fallback for an empty tool error")
    }
    public enum Validation {
        public static let dateUnavailable = String(
            localized: "That date isn’t available", bundle: .module, comment: "The chosen date is disabled")
        public static let enterCompleteDate = String(
            localized: "Enter a complete date", bundle: .module, comment: "A date field is partly filled")
        public static let enterValidDate = String(
            localized: "Enter a valid date", bundle: .module, comment: "A date field holds an impossible date")
        public static let fillOutField = String(
            localized: "Please fill out this field.", bundle: .module, comment: "A required field is empty")
        public static func chooseOrLater(_ bound: String) -> String {
            String(
                localized: "Choose \(bound) or later", bundle: .module,
                comment: "A value is before the minimum; %@ is the minimum")
        }
        public static func chooseOrEarlier(_ bound: String) -> String {
            String(
                localized: "Choose \(bound) or earlier", bundle: .module,
                comment: "A value is after the maximum; %@ is the maximum")
        }
    }
    public enum Accessibility {
        public static let assistant = String(
            localized: "Assistant", bundle: .module, comment: "Name for the assistant participant")
        public static let chooseDate = String(
            localized: "Choose a date", bundle: .module, comment: "Date picker dialog or trigger")
        public static let message = String(localized: "Message", bundle: .module, comment: "Message input field")
        public static let readOnly = String(
            localized: "control.readOnlyHelp", defaultValue: "Read-only.", bundle: .module,
            comment: "Prefix for a read-only control’s help text")
        public static func remove(_ name: String) -> String {
            String(localized: "Remove \(name)", bundle: .module, comment: "Remove control; %@ names the item")
        }
    }
}

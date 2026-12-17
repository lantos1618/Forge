import Foundation

/// Verbatim showcase configuration plus a deterministic, local demo host.
/// These functions never execute the described Gmail or Linear actions.
public enum UIAgentComposerFixtures {
    public static let document =
        "Q3 revenue grew 18% to €2.4M, driven by annual Pro upgrades. Churn fell to 2.1%, but EU payment failures doubled after the processor change in August."
    public static let items: [UIAgentComposer.WorkspaceItem] = [
        .init(label: "Invoice #1042", title: "Invoice #1042", subtitle: "Acme GmbH · €4,280 · overdue", icon: "📄"),
        .init(label: "auth.ts · L42–58", title: "auth.ts", subtitle: "Lines 42–58 · token refresh", icon: "⌘"),
        .init(label: "Linear · ENG-812", title: "ENG-812", subtitle: "Checkout times out on retry", icon: "◎"),
    ]
    public static let connectors: [UIAgentComposer.Connector] = [
        .init(name: "Exa", description: "Web search for agents", color: "#1F2937", on: true),
        .init(name: "GitHub", description: "Repos, issues, pull requests", color: "#24292F", on: true),
        .init(name: "Linear", description: "Issues and projects", color: "#5E6AD2"),
        .init(name: "Slack", description: "Channels and messages", color: "#4A154B"),
        .init(name: "Google Drive", description: "Docs, Sheets, Slides", color: "#1A73E8", on: true),
        .init(name: "Notion", description: "Pages and databases", color: "#37352F"),
        .init(name: "Postgres", description: "MCP server · read-only SQL", color: "#336791"),
        .init(name: "Filesystem", description: "MCP server · local files", color: "#0F766E"),
        .init(name: "Stripe", description: "Payments and invoices", color: "#635BFF"),
    ]
    public static let models: [UIAgentComposer.Model] = [
        .init(
            name: "Opus 5.5", vendor: "Anthropic", speeds: ["Normal", "Fast"],
            efforts: ["Low", "Medium", "High", "Max"], wordDelays: ["Fast": 26]),
        .init(
            name: "Sonnet 5.5", vendor: "Anthropic", speeds: ["Normal", "Fast"], efforts: ["Low", "Medium", "High"],
            wordDelays: ["Fast": 26]),
        .init(name: "Haiku 5.5", vendor: "Anthropic", speeds: ["Normal"], efforts: ["Low", "Medium"]),
        .init(
            name: "Reasoner R2", vendor: "Provider B", speeds: ["Normal", "Priority"],
            efforts: ["Minimal", "Low", "Medium", "High", "Ultra"], wordDelays: ["Priority": 30]),
        .init(
            name: "Open 70B", vendor: "Fast host", speeds: ["Normal", "Fast", "Ultra fast"],
            efforts: ["Off", "Low", "High"], wordDelays: ["Fast": 26, "Ultra fast": 14]),
    ]
    public static let samples: [UIAgentComposer.Sample] = [
        .init(
            title: "Attach sample", description: "Adds a demo report.pdf",
            files: [.init(id: "sample-q3-report", name: "Q3 report.pdf", mimeType: "application/pdf", bytes: 248000)])
    ]
    public static func model() -> UIAgentComposer {
        .init(
            items: items, document: document, models: models, connectors: connectors, samples: samples,
            hint: "Try: “Summarise the invoice and draft a reminder”", canAddConnector: true)
    }
    public static func response(to request: UIAgentComposer.Request) -> UIAgentComposer.Reply {
        let text = request.draft.text
        let files = request.draft.files
        let context = request.draft.context
        let about = context.first ?? files.first?.name ?? "that"
        let more = context.count + files.count - 1
        let fast = ["fast", "priority"].contains { request.settings.speed.lowercased().contains($0) }
        let reply =
            "Looking at \(about)\(more>0 ? " and \(more) more":""). \(fast ? "Quick take:":"Here’s what I found:") the key points are clear and I’ve drafted next steps below."
        let email = ["send", "email", "remind"].contains { text.lowercased().contains($0) }
        let act = ["send", "email", "remind", "create", "open", "post", "deploy", "delete"].contains {
            text.lowercased().contains($0)
        }
        guard act, request.mode.id != "yolo", request.mode.id != "approve" || email else { return .init(text: reply) }
        let action: UIAgentComposer.Action
        if email {
            action = .init(
                tool: "gmail.send", summary: "Send “Invoice #1042 is overdue” to the Northwind billing contacts",
                args: [
                    "subject": .string("Invoice #1042 is overdue"),
                    "attachments": .string(files.isEmpty ? "none" : files.map(\.name).joined(separator: ", ")),
                ], recipients: ["ap@northwind.example", "sam.lee@northwind.example"])
        } else {
            action = .init(
                tool: "linear.createIssue",
                summary: "Create an issue: “\(text.count>60 ? String(text.prefix(57))+"…":text)”",
                args: ["team": .string("Launch"), "priority": .string("High")])
        }
        return .init(text: reply, needsApproval: action)
    }
    public static func approvalDelay(approved: Bool) -> Double { approved ? 0.7 : 0.15 }
}

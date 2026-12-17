import Foundation

extension UIAssistantChat {
    public static let demoStarters = [
        "Summarise this week", "Draft a reply to Sam", "What’s blocking launch?", "Chart MRR this year",
        "Top customers table", "Write a retry snippet",
    ]
    public static let demoCommands: [Command] = [
        .init("/chart", prompt: demoStarters[3], hint: "Line chart from billing"),
        .init("/table", prompt: demoStarters[4], hint: "Ranked table with status"),
        .init("/code", prompt: demoStarters[5], hint: "Code block with copy"),
        .init("/summary", prompt: demoStarters[0], hint: "Summary with sources"),
        .init("/draft", prompt: demoStarters[1], hint: "Email with approval"),
        .init("/blockers", prompt: demoStarters[2], hint: "Checklist of blockers"),
    ]
    public static let demoMRR: [Double] = [29.6, 30.1, 31.4, 31.9, 32.6, 36.2, 37, 38.1, 39.4, 40.2, 41.3].map {
        $0 * 1000
    }
    public static let demoMonths = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov"]
    public static let demoRetry = """
        async function withRetry(fn, { retries = 3, base = 300 } = {}) {
          for (let i = 0; ; i++) {
            try { return await fn(); }
            catch (err) {
              if (i >= retries || err.status < 500) throw err;
              const wait = base * 2 ** i * (0.5 + Math.random());
              await new Promise(r => setTimeout(r, wait));
            }
          }
        }
        """
    public static let demoCustomers: [UIDataGrid.Row] = [
        ("Northwind", "Enterprise", "Active", 3904), ("Quill Labs", "Team", "Active", 3900),
        ("Helix Bio", "Enterprise", "Trial", 3672), ("Meridian", "Team", "Active", 2960),
        ("Arcwise", "Pro", "Trial", 2811),
    ].map {
        .init(
            key: .string($0.0),
            values: ["company": .text($0.0), "plan": .text($0.1), "status": .text($0.2), "mrr": .number(Double($0.3))])
    }
    public static let demoSources: [UICitationSource] = [
        .init(title: "Linear", domain: "Weekly digest", color: .hex(0x5E6AD2)),
        .init(title: "Slack", domain: "#launch, 34 messages", color: .hex(0x16A34A)),
        .init(title: "Notion", domain: "Launch checklist", color: .hex(0x71717A)),
    ]
    public static func demoResponse(_ question: String) -> Script {
        let q = question.lowercased()
        func has(_ words: [String]) -> Bool { words.contains { q.contains($0) } }
        if has(["chart", "mrr", "revenue", "graph"]) {
            return .init(
                tool: [
                    "Querying billing", "Queried billing",
                    "sql: SELECT month, SUM(mrr) FROM subscriptions GROUP BY 1 → 11 rows",
                ],
                versions: [
                    "MRR grew 38% this year, from €29.6k to €41.3k, with the biggest jump in June after the annual plan launched."
                ], part: .chart, followUps: [demoStarters[4], demoStarters[5]])
        }
        if has(["table", "customer", "top"]) {
            return .init(
                tool: ["Ranking customers", "Ranked customers", "customers.top(by=\"mrr\", limit=5)"],
                versions: [
                    "Your top five customers make up 31% of MRR. Two are on trial, worth a nudge before month end."
                ], part: .table, followUps: [demoStarters[3]])
        }
        if has(["code", "snippet", "retry"]) {
            return .init(
                tool: ["Reading flow docs", "Read flow docs", "docs.search(\"retries backoff\") → 3 pages"],
                versions: [
                    "Here’s a retry wrapper with exponential backoff and jitter. It stops on 4xx errors, which won’t succeed on retry."
                ], part: .code, followUps: [demoStarters[0]])
        }
        if has(["week", "summar"]) {
            return .init(
                tool: [
                    "Reading 34 messages", "Read 34 messages", "threads.search(since=\"7d\") → 34 messages, 6 threads",
                ],
                versions: [
                    "This week: the redesign moved into build, two bugs were fixed before release, and launch slipped to Thursday because legal review is still open.",
                    "Short version: build started, two bugs fixed, launch is now Thursday pending legal.",
                ], part: .sources, followUps: [demoStarters[3], demoStarters[2]])
        }
        if has(["reply", "sam", "draft", "email"]) {
            return .init(
                tool: ["Reading thread with Sam", "Read thread with Sam", "threads.get(\"Sam\") → 5 messages"],
                versions: [
                    "Hi Sam, thanks for the notes. I’ve applied the copy changes and moved the CTA above the fold. Could you take another look by Wednesday?",
                    "Hey Sam, done. Copy updated and CTA moved up. Mind a quick re-review before Wednesday?",
                ], part: .approval, followUps: [demoStarters[0]])
        }
        if has(["block", "launch"]) {
            return .init(
                tool: [
                    "Checking open issues", "Checked open issues", "issues.list(label=\"launch\", state=\"open\") → 3",
                ],
                versions: [
                    "Three things: legal sign-off on the new terms, one payment bug on Safari, and final hero images. Legal is the critical path."
                ], part: .checklist, followUps: [demoStarters[4], demoStarters[1]])
        }
        return .init(
            tool: ["Searching workspace", "Searched workspace", "search(query) → 0 exact matches"],
            versions: [
                "I didn’t find anything specific for that. Try a starter, or type / to see what I can show you."
            ], followUps: [demoStarters[0], demoStarters[3]])
    }
}

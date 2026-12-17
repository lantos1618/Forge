import Foundation

/// Exact AGENT_WORKFLOWS / AGENT_WORKFLOW_ORDER from v0.13 examples/workflows.tsx.
public enum UIWorkflowMachinesExamples {
    public static let order = ["feature", "purchase", "regression"]
    public static let agentWorkflows: UIWorkflowMachinesGraph = {
        typealias S = UIWorkflowMachinesDefinition.State
        func state(
            _ id: String, _ line: String, _ station: String, _ label: String, _ next: String? = nil,
            work: Double? = nil, orch: Bool = false, hitl: Bool = false, trigger: Bool = false
        ) -> S {
            .init(
                id,
                .init(
                    line: line, station: station, label: label, work: work, orch: orch, hitl: hitl, trigger: trigger,
                    next: next.map { .state($0) }))
        }
        let feature = UIWorkflowMachinesDefinition(
            name: "Feature spec", event: "doc.changed", start: "index",
            states: [
                state("index", "memory", "Index", "Change detected", "recall", trigger: true),
                state("recall", "memory", "Recall", "Recall: load context", "route", work: 1),
                state("route", "memory", "Research", "Research routes to Analyst", "analyst", orch: true),
                state("analyst", "research", "Analyst", "Analyst: write spec", "product", work: 2.2),
                .init(
                    "product",
                    .init(
                        line: "research", station: "Product", label: "Product forks review", orch: true,
                        fork: ["grade", "risk"], join: "deploy")),
                state("grade", "evals", "Grader", "Grader: run evals", "back", work: 1.8),
                state("risk", "approvals", "Risk", "Risk: check exposure", "back", work: 1.4),
                state("deploy", "research", "Deploy", "Deploy: ship", "done", work: 1),
            ], emits: { _ in "deploy.finished" })
        let purchase = UIWorkflowMachinesDefinition(
            name: "Purchase", event: "invoice.received", start: "index",
            states: [
                state("index", "memory", "Index", "Invoice detected", "recall", trigger: true),
                state("recall", "memory", "Recall", "Recall: vendor history", "route", work: 0.8),
                state("route", "memory", "Research", "Research routes to Payments", "pay", orch: true),
                state("pay", "payments", "Pay agent", "Pay agent: draft PO", "finance", work: 2),
                .init(
                    "finance",
                    .init(
                        line: "payments", station: "Finance", label: "Finance checks amount", orch: true,
                        next: .decide { j in
                            (j.data["amount"]?.number ?? 0) > 10000 && !(j.data["approved"]?.bool ?? false)
                                ? "risk" : "ledger"
                        },
                        guardLabel: "amount > 10k", outcomes: [.init("risk", "> 10k"), .init("ledger", "≤ 10k")])),
                .init(
                    "risk",
                    .init(
                        line: "approvals", station: "Risk", label: "Risk: approve spend", work: 1.8, hitl: true,
                        next: .decide { j in
                            j.data["approved"] = .bool(true)
                            return "financeBack"
                        }, outcomes: [.init("financeBack", "approved")])),
                state("financeBack", "approvals", "Finance", "Back to Finance", "ledger", orch: true),
                state("ledger", "payments", "Ledger", "Ledger: book entry", "done", work: 1),
            ], emits: { _ in "payment.booked" },
            initialData: { ["amount": .number([3400, 12000, 7800, 18500][$0 % 4])] },
            title: { j in
                let f = NumberFormatter()
                f.locale = Locale(identifier: "en_GB")
                f.numberStyle = .decimal
                return "Purchase CHF " + (f.string(from: NSNumber(value: j.data["amount"]?.number ?? 0)) ?? "0")
            })
        let regression = UIWorkflowMachinesDefinition(
            name: "Regression fix", short: "Regression", event: "test.failed", start: "index",
            states: [
                state("index", "memory", "Index", "Failing test detected", "recall", trigger: true),
                state("recall", "memory", "Recall", "Recall: last green build", "route", work: 0.8),
                state("route", "memory", "Research", "Research routes to Analyst", "analyst", orch: true),
                state("analyst", "research", "Analyst", "Analyst: write fix", "product", work: 1.6),
                state("product", "research", "Product", "Product sends to evals", "grade", orch: true),
                .init(
                    "grade",
                    .init(
                        line: "evals", station: "Grader", label: "Grader: rerun suite", work: 1.8,
                        next: .decide { j in
                            let attempt = j.data["attempt"]?.number ?? 0
                            j.data["attempt"] = .number(attempt + 1)
                            return attempt >= 1 || Double.random(in: 0..<1) < 0.55 ? "ship" : "retry"
                        }, guardLabel: "tests pass?", outcomes: [.init("ship", "pass"), .init("retry", "fail")])),
                state("retry", "evals", "Product", "Tests failed: retry", "analyst", orch: true),
                state("ship", "evals", "Product", "Tests green", "deploy", orch: true),
                state("deploy", "research", "Deploy", "Deploy: ship fix", "done", work: 0.8),
            ], emits: { _ in "deploy.finished" })
        let intake = UIWorkflowMachinesDefinition(
            name: "Customer request", short: "Request", event: "request.received", start: "intake",
            states: [
                state("intake", "research", "Intake", "Request received", "route"),
                state("route", "research", "Research", "Research triages", "analyst", orch: true),
                state("analyst", "research", "Analyst", "Analyst: scope request", "product", work: 1.6),
                state("product", "research", "Product", "Product asks for sign-off", "human", orch: true),
                state("human", "approvals", "Human", "Human: approve scope", "signed", work: 1.4, hitl: true),
                state("signed", "approvals", "Product", "Approved", "deploy", orch: true),
                state("deploy", "research", "Deploy", "Deploy: ship", "done", work: 0.9),
            ], emits: { _ in "deploy.finished" })
        let smoke = UIWorkflowMachinesDefinition(
            name: "Smoke test", event: "deploy.finished", start: "shipped",
            states: [
                state("shipped", "research", "Deploy", "Deploy finished", "product"),
                state("product", "research", "Product", "Product schedules checks", "grade", orch: true),
                .init(
                    "grade",
                    .init(
                        line: "evals", station: "Grader", label: "Grader: smoke suite", work: 1.2,
                        next: .decide { j in
                            let failed = Double.random(in: 0..<1) < 0.25
                            j.data["failed"] = .bool(failed)
                            return failed ? "done" : "report"
                        }, guardLabel: "smoke passes?",
                        outcomes: [.init("report", "pass"), .init("done", "fail → test.failed")])),
                state("report", "evals", "Evals", "Evals: publish report", "done", work: 0.8),
            ], emits: { $0.data["failed"]?.bool == true ? "test.failed" : nil })
        let audit = UIWorkflowMachinesDefinition(
            name: "Payment audit", short: "Audit", event: "payment.booked", start: "booked",
            states: [
                state("booked", "payments", "Ledger", "Payment booked", "finance"),
                state("finance", "payments", "Finance", "Finance routes to Audit", "audit", orch: true),
                state("audit", "approvals", "Audit", "Audit: reconcile entry", "done", work: 1.6),
            ])
        return try! .init([
            .init("feature", feature), .init("purchase", purchase), .init("regression", regression),
            .init("intake", intake), .init("smoke", smoke), .init("audit", audit),
        ])
    }()
}

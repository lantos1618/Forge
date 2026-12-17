import Foundation

/// Exact AISection.tsx:403 fixture from pinned source
/// 83a885a0c3893547752ca8f33aea8c3add2ede92.
public enum UIModelComparisonFixtures {
    public static let prompt = "Summarise why our yearly plan should be 20% cheaper, in two sentences."
    public static let models: [UIModelComparison.Model] = [
        .init(
            name: "Fast", tier: "Speed tier", color: .success, colorToken: "var(--c4)", firstToken: 0.2, speed: 22,
            tps: 210, cost: "$0.0004",
            text:
                "A 20% yearly discount matches what most SaaS companies offer. It is worth it because yearly customers churn much less, so you earn the discount back quickly."
        ),
        .init(
            name: "Balanced", tier: "Default tier", color: .accent, colorToken: "var(--accent)", firstToken: 0.5,
            speed: 12, tps: 96, cost: "$0.002",
            text:
                "Twenty percent off yearly is the market norm, so it won’t look unusual. Because annual customers churn about 3× less and your yearly users stay ~31 months, the discount pays for itself within the first quarter."
        ),
        .init(
            name: "Deep", tier: "Reasoning tier", color: .hex(0xFB923C), colorToken: "var(--c3)", firstToken: 1.4,
            speed: 7, tps: 44, cost: "$0.011",
            text:
                "Price the yearly plan at €19/month (20% off). It aligns with the median benchmark, and with annual churn 3.4× lower and a 31-month average lifetime in your data, expected revenue per customer rises roughly 40% despite the discount."
        ),
    ]
    public static let voteLatency = 0.3
    public static func model() -> UIModelComparison {
        .init(prompt: prompt, models: models, autoRun: true, canVote: true)
    }
}

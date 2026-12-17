/// Recorded source payloads from OneShot UI's shared data.
/// Prices are illustrative samples, not provider price quotes.
public enum UIAgentRunFixtures {
    public enum Source: String, CaseIterable, Sendable {
        case otel
        case aiSDK = "ai-sdk"
        case langgraph
        public var label: String {
            switch self {
            case .otel: return "OpenTelemetry"
            case .aiSDK: return "AI SDK"
            case .langgraph: return "LangGraph"
            }
        }
    }
    public static let commit = OneShotSharedData.commit
    public static let aiSDKResultEnded = OneShotSharedData.aiSDKResultEnded
    public static let pricing = OneShotSharedData.pricing
    public static func run(_ source: Source) -> UIAgentRun {
        switch source {
        case .otel: return UIAgentRunAdapters.fromOtel(otel, options: .init(pricing: pricing))
        case .aiSDK:
            return UIAgentRunAdapters.fromAISDKResult(
                aiSDK, options: .init(name: "Research assistant", endedAt: .number(aiSDKResultEnded), pricing: pricing))
        case .langgraph:
            return UIAgentRunAdapters.fromLangGraphEvents(
                langGraph.array ?? [],
                options: .init(pricing: pricing, agentNodes: ["planner", "writer"], name: "Trip planner"))
        }
    }
    public static let otel = OneShotSharedData.decode(UIAgentRunJSON.self, from: "otel")
    public static let aiSDK = OneShotSharedData.decode(UIAgentRunJSON.self, from: "ai-sdk")
    public static let langGraph = OneShotSharedData.decode(UIAgentRunJSON.self, from: "langgraph")
}

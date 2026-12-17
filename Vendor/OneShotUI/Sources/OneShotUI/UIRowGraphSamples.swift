import Foundation

/// Literal authored examples from pinned graphs.tsx. Large chat generation is
/// lazy and deterministic; rendering never generates messages or random values.
public enum UIRowGraphSamples {
    public static let ast =
        "const total = cart.reduce((sum, item) =>\n  sum + item.price * item.qty, 0)\nconst discount = total > 100 ? total * 0.1 : 0\nif (discount > 0) notify(user, \"You saved \" + discount)"
    public static let chat: [UIChatBranchMessage] = [
        .init(
            id: "u1", role: "user",
            text: "Plan three days in Lisbon in March. I like walking, food and a bit of history.", parentID: nil),
        .init(
            id: "a1", role: "assistant",
            text:
                "Here's a plan that keeps the hills manageable and leaves room for long lunches.\n\n## Day 1 · Baixa, Alfama and the castle\n- **Morning:** start at *Praça do Comércio*, walk up Rua Augusta and take the Santa Justa lift.\n- **Afternoon:** Alfama on foot. Stop at the *Miradouro de Santa Luzia*, then **Castelo de São Jorge** before 4 pm (the light is best).\n- **Evening:** dinner in Alfama; most fado houses start around 8:30 pm.\n\n## Day 2 · Belém\n- Tram 15 from Praça da Figueira (about 25 min).\n- Jerónimos Monastery, then the *pastéis de Belém* queue moves faster than it looks.\n- Walk the river to the MAAT at sunset.\n\n## Day 3 · Sintra (day trip)\n| | Option | Time |\n|---|---|---|\n| Train | Rossio → Sintra | 40 min |\n| Pena Palace | timed ticket | 2 h |\n| Quinta da Regaleira | the initiation well | 1.5 h |\n\n> March is mild (15–18 °C) but showery: pack a light rain jacket, and book Pena tickets online.",
            parentID: "u1"),
        .init(id: "u2", role: "user", text: "Make day 2 about food instead.", parentID: "a1"),
        .init(
            id: "a2", role: "assistant",
            text:
                "Day 2, rebuilt around food: **Mercado da Ribeira** for a late breakfast, a *bifana* in Bairro Alto, then a tasca dinner in Graça (book ahead on Saturdays).",
            parentID: "u2"),
        .init(id: "u3", role: "user", text: "What if it rains all day?", parentID: "a2"),
        .init(
            id: "a3", role: "assistant",
            text:
                "Rain plan: the **Tile Museum** (Museu do Azulejo) in the morning, lunch at the covered Time Out Market, and the *Gulbenkian* in the afternoon. All three are a short taxi apart.",
            parentID: "u3"),
        .init(id: "u2b", role: "user", text: "Make day 2 about museums instead.", parentID: "a1"),
        .init(
            id: "a2b", role: "assistant",
            parts: [
                .tool(
                    name: "search_museums", arguments: #"{"city":"Lisbon","month":"March","open":"Tuesday"}"#,
                    result:
                        #"[{"name":"Gulbenkian Museum","closes":"18:00"},{"name":"MAAT","closes":"19:00"},{"name":"National Tile Museum","closes":"18:00"}]"#
                ),
                .text(
                    "All three are open on Tuesdays in March. Day 2: **Gulbenkian** in the morning (allow 2 h), the **Tile Museum** after lunch, and the **MAAT** for the river view at the end of the day."
                ),
            ], parentID: "u2b"),
        .init(
            id: "a2c", role: "assistant",
            text:
                "A lighter museum day: just the **Tile Museum** and a long walk through Graça to the *Miradouro da Senhora do Monte*.",
            parentID: "u2b"),
        .init(id: "u4", role: "user", text: "Can you book a fado show for day 1?", parentID: "a3"),
        .init(
            id: "a4", role: "assistant",
            text:
                "I can’t book it for you, but *Clube de Fado* and *Tasca do Chico* both take reservations online; Tasca do Chico doesn’t, so arrive by 8 pm.",
            parentID: "u4"),
        .init(id: "u5", role: "user", text: "Combine the food day and the museum day.", parents: ["a3", "a2b"]),
        .init(
            id: "a5", role: "assistant",
            text:
                "Combined day 2: **Gulbenkian** at opening, lunch at **Mercado da Ribeira**, the **Tile Museum** in the afternoon, and a tasca dinner in Graça. If it rains, swap the walk for a taxi; everything indoors stays the same.",
            parentID: "u5"),
    ]
    public static func chatHistory(_ count: Int = 2000) -> [UIChatBranchMessage] {
        let questions = chat.filter { $0.role == "user" }
        let answers = chat.filter { $0.role == "assistant" && $0.parents == nil }
        var result: [UIChatBranchMessage] = []
        var parent: String?
        var k = 0
        while result.count < max(0, count) {
            var q = questions[k % questions.count]
            var a = answers[k % answers.count]
            if k % 13 == 6 {
                result.append(.init(id: "q\(k)e", role: "user", text: q.text + " (edited)", parentID: parent))
                result.append(
                    .init(
                        id: "a\(k)e", role: "assistant", text: answers[(k + 1) % answers.count].text, parentID: "q\(k)e"
                    ))
            }
            q.id = "q\(k)"
            q.parentID = parent
            q.parents = nil
            result.append(q)
            if k % 9 == 4 {
                result.append(
                    .init(
                        id: "a\(k)r", role: "assistant", text: answers[(k + 2) % answers.count].text, parentID: "q\(k)")
                )
            }
            a.id = "a\(k)"
            a.parentID = "q\(k)"
            a.parents = nil
            result.append(a)
            parent = a.id
            k += 1
        }
        return result
    }
    public static let agent: [UIAgentLaneStep] = [
        .init(id: "plan", name: "Plan the change", status: .done, milliseconds: 2100),
        .init(
            id: "web", name: "Search the docs", tool: "web.search", status: .done, milliseconds: 3400, after: ["plan"]),
        .init(
            id: "repo", name: "Read the codebase", tool: "repo.grep", status: .done, milliseconds: 5200, after: ["plan"]
        ),
        .init(
            id: "db", name: "Check the schema", tool: "db.describe", status: .done, milliseconds: 900, after: ["plan"]),
        .init(id: "join", name: "Combine findings", status: .done, milliseconds: 1800, after: ["repo", "web", "db"]),
        .init(
            id: "code", name: "Write the migration", tool: "fs.write", status: .done, milliseconds: 7300,
            after: ["join"]),
        .init(id: "tests", name: "Write tests", tool: "fs.write", status: .done, milliseconds: 4100, after: ["join"]),
        .init(
            id: "run1", name: "Run tests", tool: "shell", status: .failed, milliseconds: 12600,
            after: ["code", "tests"], note: "2 failing"),
        .init(
            id: "fix", name: "Fix the null check", tool: "fs.edit", status: .done, milliseconds: 2600, after: ["run1"]),
        .init(
            id: "run2", name: "Run tests again", tool: "shell", status: .done, milliseconds: 11900, after: ["fix"],
            note: "48 passed"),
        .init(id: "review", name: "Review the diff", status: .active, after: ["run2"]),
        .init(id: "pr", name: "Open a pull request", tool: "github.pr", status: .pending, after: ["review"]),
    ]
    public static let dependencies: [UIDependencyLanePackage] = [
        .init(
            name: "my-app", version: "1.4.0", size: 182000,
            dependencies: ["@lyndon/ui", "react-dom", "react", "zod", "date-fns"]),
        .init(name: "@lyndon/ui", version: "0.8.0", size: 2_410_000, dependencies: ["react", "react-dom", "motion"]),
        .init(name: "motion", version: "14.10.1", size: 1_120_000, dependencies: ["framer-motion", "tslib"]),
        .init(
            name: "framer-motion", version: "14.10.1", size: 2_980_000,
            dependencies: ["motion-dom", "motion-utils", "tslib", "react"]),
        .init(name: "motion-dom", version: "14.10.0", size: 612000, dependencies: ["motion-utils"]),
        .init(name: "motion-utils", version: "14.9.0", size: 96000, dependencies: []),
        .init(name: "react-dom", version: "19.3.1", size: 6_840_000, dependencies: ["react", "scheduler"]),
        .init(name: "scheduler", version: "0.27.0", size: 92000, dependencies: []),
        .init(name: "react", version: "19.3.1", size: 218000, dependencies: []),
        .init(name: "zod", version: "4.2.0", size: 4_100_000, dependencies: []),
        .init(name: "date-fns", version: "4.1.0", size: 22_500_000, dependencies: []),
        .init(name: "tslib", version: "2.8.1", size: 52000, dependencies: []),
    ]
}

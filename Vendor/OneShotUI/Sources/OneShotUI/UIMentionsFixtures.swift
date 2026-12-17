import Foundation

/// Pinned v0.13 examples/editor.tsx. The showcase editor starts empty.
public enum UIMentionsFixtures {
    public static let people: [UIMentionPerson] = [
        .init(id: "al", name: "Alex Lee", sub: "Design"), .init(id: "bk", name: "Bea Kim", sub: "Product"),
        .init(id: "cm", name: "Chris Moe", sub: "Engineering"), .init(id: "dn", name: "Dana Ng", sub: "Research"),
        .init(id: "ep", name: "Eli Park", sub: "Sales"),
    ]
    public static let commands: [UIMentionCommand] = [
        .init(cmd: "/todo", hint: "Create a task"), .init(cmd: "/remind", hint: "Set a reminder"),
        .init(cmd: "/poll", hint: "Start a poll"), .init(cmd: "/giphy", hint: "Insert a GIF"),
        .init(cmd: "/code", hint: "Code block"),
    ]
    public static func make() -> UIMentionsInput { .init(people: people, commands: commands) }
}

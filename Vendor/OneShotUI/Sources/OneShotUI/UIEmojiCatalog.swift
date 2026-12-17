import Foundation

/// Pinned editor.tsx curated data. Accessibility fallback names are deliberately
/// not search keywords: source search only matches its explicit sparse table.
public enum UIEmojiCatalog {
    public struct Category: Sendable { public let icon, name: String, emoji: [String] }
    public static let columns = 8
    public static let categories: [Category] = [
        .init(
            icon: "😊", name: "Smileys",
            emoji: [
                "😀", "😃", "😄", "😁", "😆", "😅", "🤣", "😂", "🙂", "😉", "😊", "😇", "🥰", "😍", "🤩", "😘", "😋", "😜", "🤪", "😎", "🤓",
                "🧐", "🤔", "🤗", "🤭", "😴", "😮", "😢", "😭", "😤", "😡", "🥳",
            ]),
        .init(
            icon: "👍", name: "Gestures",
            emoji: [
                "👍", "👎", "👏", "🙌", "👐", "🤝", "🙏", "✌️", "🤞", "🤟", "🤘", "👌", "🤌", "👋", "💪", "✍️", "👀", "🧠", "🫶", "❤️", "🧡",
                "💛", "💚", "💙", "💜", "🖤", "🤍", "💯", "✨", "🔥", "⭐", "🎉",
            ]),
        .init(
            icon: "🐶", name: "Nature",
            emoji: [
                "🐶", "🐱", "🐭", "🐹", "🐰", "🦊", "🐻", "🐼", "🐨", "🐯", "🦁", "🐮", "🐸", "🐵", "🐔", "🐧", "🐦", "🦄", "🐝", "🦋", "🌸",
                "🌻", "🌲", "🌵", "🍀", "🌍", "🌙", "☀️", "⛅", "🌈", "❄️", "🌊",
            ]),
        .init(
            icon: "🍕", name: "Food",
            emoji: [
                "🍎", "🍐", "🍊", "🍋", "🍌", "🍉", "🍇", "🍓", "🫐", "🍒", "🥑", "🥦", "🥕", "🌽", "🍞", "🧀", "🍳", "🥞", "🍔", "🍟", "🍕",
                "🌮", "🍣", "🍜", "🍩", "🍪", "🎂", "🍫", "☕", "🍵", "🥤", "🍷",
            ]),
        .init(
            icon: "🚀", name: "Objects",
            emoji: [
                "🚀", "✈️", "🚗", "🚲", "⛵", "🏠", "🏔️", "💻", "⌨️", "📱", "📷", "🎧", "🎮", "💡", "🔒", "🔑", "🔧", "🧪", "📈", "📌", "📎",
                "✏️", "📚", "🗂️", "📅", "⏰", "💰", "🎁", "🏆", "🎯", "🧩", "✅",
            ]),
    ]
    public static let info: [String: [String]] = [
        "👍": ["thumbs up", "yes", "like"],
        "👎": ["thumbs down", "no", "dislike"],
        "🔥": ["fire", "hot"],
        "🎉": ["party popper", "tada", "celebrate"],
        "❤️": ["red heart", "love"],
        "😂": ["face with tears of joy", "laugh"],
        "🤣": ["rolling on the floor laughing", "laugh"],
        "🚀": ["rocket", "launch", "ship"],
        "✅": ["check mark", "done", "yes"],
        "👀": ["eyes", "look"],
        "🙏": ["folded hands", "thanks", "pray", "please"],
        "💯": ["hundred points"],
        "🍕": ["pizza"],
        "☕": ["hot beverage", "coffee"],
        "🐶": ["dog face", "puppy"],
        "🐱": ["cat face"],
        "😍": ["smiling face with heart eyes", "love"],
        "🤔": ["thinking face", "hmm"],
        "😎": ["smiling face with sunglasses", "cool"],
        "✨": ["sparkles"],
        "😀": ["grinning face", "smile", "happy"],
        "😊": ["smiling face with smiling eyes", "smile", "blush", "happy"],
        "🙂": ["slightly smiling face", "smile"],
        "😉": ["winking face", "wink"],
        "😢": ["crying face", "sad", "cry"],
        "😭": ["loudly crying face", "cry", "sob"],
        "😡": ["enraged face", "angry"],
        "🥳": ["partying face", "party", "celebrate"],
        "👏": ["clapping hands", "clap", "applause"],
        "🙌": ["raising hands", "hooray"],
        "👋": ["waving hand", "wave", "hello", "hi"],
        "💪": ["flexed biceps", "strong", "muscle"],
        "⭐": ["star"],
        "🌈": ["rainbow"],
        "☀️": ["sun"],
        "🍎": ["red apple"],
        "🍔": ["hamburger", "burger"],
        "🍩": ["doughnut", "donut"],
        "🎂": ["birthday cake"],
        "🍷": ["wine glass"],
        "💡": ["light bulb", "idea"],
        "🏆": ["trophy", "win"],
        "🎯": ["direct hit", "target", "goal"],
        "💻": ["laptop", "computer"],
        "📅": ["calendar", "date"],
    ]
    public static let all = categories.flatMap(\.emoji)
    private static let names = Dictionary(uniqueKeysWithValues: all.map { ($0, info[$0]?.first ?? fallbackName($0)) })
    public static func name(_ emoji: String) -> String { names[emoji] ?? fallbackName(emoji) }
    private static func fallbackName(_ emoji: String) -> String {
        let names = emoji.unicodeScalars.filter { $0.value != 0x200D && !(0xFE00...0xFE0F).contains($0.value) }
            .compactMap { $0.properties.name }
        return names.isEmpty ? emoji : names.joined(separator: ", ").lowercased()
    }
    public static func matches(_ emoji: String, term: String) -> Bool {
        info[emoji]?.contains { $0.contains(term) } ?? false
    }
    public static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
    }
}

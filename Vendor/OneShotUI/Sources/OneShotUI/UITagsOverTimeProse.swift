import Foundation

extension UITagsOverTime.View {
    public var prose: (description: String, good: String, breaks: String) {
        switch self {
        case .auto:
            return (
                "Pins while they fit in two rows, the rug while it fits in three, rollups after that. Room for all three is reserved (reserve=\"max\"), so the plot never moves: drag the width or switch the day.",
                "One setting for phone and desktop. With reserve=\"max\" switching never moves the plot, which suits live data.",
                "The view changes with width and data, so phone and desktop look different. The reserved room is empty on a light day (the default, reserve=\"current\", eases the height instead)."
            )
        case .pins:
            return (
                "Each tag sits on the curve where it happened, stacking when they collide (as in glucose apps and stock-chart news bubbles).",
                "Cause and effect at a glance: the 💧 sits right where the line steps up. Friendly and easy to read.",
                "A busy day piles pins on the line. Stacks get tall fast and the rest fold into “+N”."
            )
        case .rug:
            return (
                "Tags in a strip under the time axis, a row per collision (as in event strips under activity charts).",
                "Keeps the line clean. Icons stay big enough to tap, and it is easy to scan for “when did I smoke?”.",
                "Your eye travels down to match an icon to the line. Clusters need rows, then “+N more”."
            )
        case .flags:
            return (
                "A dashed rule per tag, labelled with a flag (as in Grafana point annotations and Datadog event overlays).",
                "Precise: you see exactly what the line did before and after each tag.",
                "Feels like a monitoring tool. A busy day turns into a barcode and most flags drop out."
            )
        case .dots:
            return (
                "Spans (lunch, moving, lying down, slouch spells) shaded behind the line, with a thin cap; point tags as dots.",
                "The right shape for things that last. It explains the flat and sagging parts of the line instantly.",
                "Only works for spans. Point tags still need dots, so it pairs with another style."
            )
        case .rollup:
            return (
                "Count chips per time bin, the bin size picked from the width (as in zoomed-out event rollups).",
                "Never clutters, however much you log. “💧 × 3, 14:00 to 14:30” is honest and readable.",
                "Loses exact times until you hover. Bins are arbitrary: best as the zoomed-out view of Pins or Rug."
            )
        case .ribbon:
            return (
                "Posture as one strip of contiguous states, logged tags pinned above and lunch as a bar below (as in sleep-stage bars and Toggl or RescueTime day timelines).",
                "The whole day in one compact strip: good posture against slouching at a glance, with tags pinned above. Fits widgets and phones.",
                "Drops the points line, so the score story is gone. One-minute slivers need a minimum width and a bigger hit area to tap."
            )
        case .journal:
            return (
                "The points line with dots, and the day’s log beside it (as in Oura and WHOOP journals). Hover or focus either side to light up the other; the list scrolls to the lit tag.",
                "Every tag gets words, a time and edit or delete. Hovering either side lights up the other, and the list scrolls to follow.",
                "Needs width, so it stacks on phones, and there are two places to look. Long days need a scrolling, virtualised list."
            )
        }
    }
}

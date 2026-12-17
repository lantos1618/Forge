import Foundation

/// Direct Swift translation of examples/canvas.tsx + canvas-demo.ts at the
/// pinned0.13.0 source. These are whole documents, not cumulative mutations.
public enum UIAICanvasFixtures {
    public struct Script: Sendable, Equatable { public let prompt, reply, code: String }
    public static let intro =
        "I made a pricing card in the canvas. Ask me to change it, or tap a line of code to ask about it."
    public static let file = "pricing-card.html"
    public static let latency = 0.7
    public static let scripts: [Script] = [
        .init(
            prompt: "Make the button rounder",
            reply: "Rounded the button into a pill and gave it a bit more padding so it reads as the main action.",
            code: pricingCard(buttonRadius: "999px", toggle: false, dark: false)),
        .init(
            prompt: "Add a monthly / yearly toggle",
            reply:
                "Added a segmented toggle. It is pure CSS, so it works without JavaScript, and the yearly price shows the discount.",
            code: pricingCard(buttonRadius: "999px", toggle: true, dark: false)),
        .init(
            prompt: "Make it dark",
            reply:
                "Inverted the card onto the theme’s primary surface. It still uses theme tokens, so it adapts to every theme.",
            code: pricingCard(buttonRadius: "999px", toggle: true, dark: true)),
    ]
    public static let initial = pricingCard(buttonRadius: nil, toggle: false, dark: false)
    public static func model() -> UIAICanvas {
        .init(
            file: file, initial: initial, canRespond: true, canExplain: false, suggestions: scripts.map(\.prompt),
            intro: intro)
    }
    public static func response(to request: UIAICanvas.Request) -> UIAICanvas.Reply {
        if let line = request.context.line { return .init(explain(line: line, text: request.context.lineText ?? "")) }
        if let script = scripts.first(where: {
            $0.prompt.lowercased() == UICommandPalette.sourceTrim(request.prompt).lowercased()
        }) {
            return .init(script.reply, code: script.code)
        }
        return .init(
            "This demo only knows its scripted edits: " + scripts.map { "“\($0.prompt)”" }.joined(separator: ", ") + "."
        )
    }
    public static func explain(line: Int, text: String) -> String {
        if text.contains("border-radius") {
            return
                "This sets how round the corners are. 999px makes a full pill; smaller values give softer rectangles."
        }
        if text.contains(":checked") {
            return
                "This highlights whichever toggle option is checked. Hidden radio inputs hold the state, so no JavaScript is needed."
        }
        if text.contains("background") {
            return
                "This sets the fill colour, which changes between the light and dark versions so text keeps enough contrast."
        }
        if text.contains("<button") {
            return "This is the call to action. It stretches to the card width so it is easy to hit on mobile."
        }
        return
            "Line \(line) is part of the card’s \(text.contains("{") || text.contains("}") || text.contains(":") ? "styles":"markup"). Ask me to change it and I’ll edit it in place."
    }
    public static func pricingCard(buttonRadius: String?, toggle: Bool, dark: Bool) -> String {
        let background = dark ? "var(--primary)" : "var(--card)"
        let foreground = dark ? "var(--on-primary)" : "var(--fg)"
        let border = dark ? "transparent" : "var(--line)"
        let muted = dark ? "color-mix(in srgb, var(--on-primary) 65%, transparent)" : "var(--fg3)"
        let padding = buttonRadius == nil ? "10px" : "12px"
        let radius = buttonRadius ?? "var(--r-md, 8px)"
        var result = """
            <style>
              /* uses the host theme tokens, so it follows Light / Dark / System and every theme */
              .card { width: 280px; padding: 24px; border-radius: var(--r-lg, 14px); font-family: var(--font);
                background: \(background); color: \(foreground);
                border: 1px solid \(border); box-shadow: var(--shadow); }
              .price { font-size: 40px; font-weight: 700; letter-spacing: -.02em; margin: 8px 0; }
              .muted { color: \(muted); font-size: 14px; }
              ul { padding-left: 18px; line-height: 1.9; font-size: 14px; }
              .cta { width: 100%; padding: \(padding); border: 0; border-radius: \(radius); font: 600 14px var(--font);
                background: var(--accent); color: var(--on-primary); }
            """
        if toggle {
            let toggleBackground = dark ? "color-mix(in srgb, var(--on-primary) 12%, transparent)" : "var(--muted)"
            let selected = dark ? "color-mix(in srgb, var(--on-primary) 22%, transparent)" : "var(--card)"
            result += """

                  .toggle { display: flex; gap: 4px; padding: 4px; border-radius: 999px; margin-bottom: 16px; font-size: 13px;
                    background: \(toggleBackground); }
                  .toggle label { flex: 1; text-align: center; padding: 4px; border-radius: 999px; cursor: pointer; }
                  #yr:checked ~ .toggle .y, #mo:checked ~ .toggle .m { background: \(selected); }
                  #yr:checked ~ .p-mo, #mo:checked ~ .p-yr { display: none; }
                  input[name="b"] { display: none; }
                """
        }
        result += "\n</style><div class=\"card\">"
        if toggle {
            result += """

                  <input type="radio" name="b" id="mo" checked><input type="radio" name="b" id="yr">
                  <div class="toggle"><label for="mo" class="m">Monthly</label><label for="yr" class="y">Yearly −20%</label></div>
                """
        }
        result += "\n  <div class=\"muted\">Pro plan</div>"
        if toggle {
            result += """

                  <div class="price p-mo">$24<span class="muted">/mo</span></div>
                  <div class="price p-yr">$19<span class="muted">/mo, billed yearly</span></div>
                """
        } else {
            result += "\n  <div class=\"price\">$24<span class=\"muted\">/mo</span></div>"
        }
        result += """

              <ul><li>Unlimited projects</li><li>Priority support</li><li>Version history</li></ul>
              <button class="cta">Start free trial</button>
            </div>
            """
        return result
    }
}

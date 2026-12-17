import Foundation

/// Authored NavigationSection NAV_MEGA, pinned at OneShot UI 0.13.0.
/// Semantic ink approximations c3→syntaxNumber / c4→syntaxString use the host
/// palette; native text metrics are measured rather than fixed browser pixels.
public enum UIMegaMenuFixtures {
    public static let products: [(title: String, detail: String, icon: IconName, tone: Ink)] = [
        ("Analytics", "Dashboards that update live", .chart, .accent),
        ("Automations", "Workflows without code", .process, .syntaxNumber),
        ("Payments", "Checkout and billing", .card, .syntaxString),
        ("Security", "SSO, audit logs, roles", .shield, .danger),
        ("Docs", "Write and share pages", .note, .muted),
        ("Global edge", "Fast everywhere", .globe, .warning),
    ]
    public static let teams = ["Engineering", "Design", "Product", "Finance"],
        sizes = ["Startups", "Scale-ups", "Enterprise"], industries = ["Fintech", "Healthcare", "Retail", "Media"]
    public static let posts = ["Designing calm dashboards", "How we cut p95 by 40%", "A guide to motion"]
    public static func menu(controlled: UIMegaMenu.Controlled? = nil, id: String = "navigation.mega") -> UIMegaMenu {
        UIMegaMenu(
            items: [
                .init(
                    id: "products", label: "Products",
                    panel: .init(
                        preferredWidth: 728,
                        measure: { width, viewport, coarse in
                            productPanel(width: width, viewport: viewport, coarse: coarse)
                        })),
                .init(
                    id: "solutions", label: "Solutions",
                    panel: .init(
                        preferredWidth: 514,
                        measure: { width, _, coarse in solutionPanel(width: width, coarse: coarse) })),
                .init(
                    id: "resources", label: "Resources",
                    panel: .init(
                        preferredWidth: 548,
                        measure: { width, _, coarse in resourcePanel(width: width, coarse: coarse) })),
                .init(id: "pricing", label: "Pricing", href: "#pages"),
            ], open: controlled, id: id)
    }
    /// Rebuild these local native children only when geometry changes.
    public static func configureChrome(_ menu: inout UIMegaMenu, width: Double, coarse: Bool = false) {
        var brand: [DrawCommand] = [
            .clipRounded(Rect(0, 7, 22, 22), 4),
            .linearGradient(
                Rect(0, 7, 22, 22), .init(0, 0), .init(1, 1), [.init(0, .accent), .init(1, .syntaxString)]), .unclip,
        ]
        brand.append(.styledText(Rect(30, 8, 86, 24), [.init("Northwind", .text, style: .init(bold: true))], 14, false))
        menu.brand = .init(width: 116, commands: brand)
        var actions = DrawingList<ControlAction>(width: 176, height: 36)
        UIControls.button("Sign in", in: Rect(0, 4, 68, 28), variant: .secondary, into: &actions)
        UIControls.button("Get started", in: Rect(76, 4, 100, 28), variant: .primary, into: &actions)
        menu.actions = .init(width: 176, commands: actions.commands)
        menu.actionRegions = ["Sign in": Rect(0, 4, 68, 28), "Get started": Rect(76, 4, 100, 28)]
        menu.actionOrder = ["Sign in", "Get started"]
        let maxText = max(1, min(420, width - 40))
        let title = UIFeedbackText.lines("Build faster with one UI kit", width: maxText, size: 22, bold: true)
        let detail = UIFeedbackText.lines(
            "Components, charts and agent views that share one set of tokens.", width: maxText, size: 13)
        let titleHeight = Double(title.count) * 27
        let detailHeight = Double(detail.count) * 19
        let badgeY = max(20, 364 - 20 - 22 - 8 - titleHeight - 8 - detailHeight)
        var underlay = DrawingList<ControlAction>(width: width, height: 364)
        UIControls.badge("Flows 2.0 is live", tone: .information, in: Rect(20, badgeY, 116, 22), into: &underlay)
        UIFeedbackText.draw(
            title, in: Rect(20, badgeY + 30, maxText, titleHeight), size: 22, pitch: 27, bold: true, into: &underlay)
        UIFeedbackText.draw(
            detail, in: Rect(20, badgeY + 38 + titleHeight, maxText, detailHeight), size: 13, pitch: 19, ink: .muted,
            into: &underlay)
        menu.underlay = underlay.commands
    }
    private static func tile(_ title: String, _ detail: String, icon: IconName, tone: Ink, id: String, in rect: Rect)
        -> UIMegaMenu.Content
    {
        let copyWidth = max(1, rect.width - 66)
        let titleLines = UIFeedbackText.lines(title, width: copyWidth, size: 13, bold: true)
        let detailLines = UIFeedbackText.lines(detail, width: copyWidth, size: 12)
        let h = max(54, 20 + Double(titleLines.count) * 18 + Double(detailLines.count) * 16)
        var list = DrawingList<ControlAction>(width: max(0, rect.x + rect.width), height: max(0, rect.y + h))
        list.commands.append(.rounded(Rect(rect.x + 10, rect.y + 10, 34, 34), 7, tone.opacity(0.14)))
        list.commands.append(.icon(Rect(rect.x + 19, rect.y + 19, 16, 16), icon, tone))
        UIFeedbackText.draw(
            titleLines, in: Rect(rect.x + 56, rect.y + 10, copyWidth, Double(titleLines.count) * 18), size: 13,
            pitch: 18, bold: true, into: &list)
        UIFeedbackText.draw(
            detailLines,
            in: Rect(
                rect.x + 56, rect.y + 10 + Double(titleLines.count) * 18, copyWidth, Double(detailLines.count) * 16),
            size: 12, pitch: 16, ink: .muted, into: &list)
        return .init(
            width: rect.width, height: h, commands: list.commands,
            links: [.init(id: id, label: title, href: "#navigation", rect: Rect(rect.x, rect.y, rect.width, h))])
    }
    private static func tileGrid(
        _ entries: [(title: String, detail: String, icon: IconName, tone: Ink)], width: Double, columns: Int,
        prefix: String
    ) -> UIMegaMenu.Content {
        let cellWidth = max(0, (width - Double(columns - 1) * 4) / Double(columns))
        var commands: [DrawCommand] = []
        var links: [UIMegaMenu.Link] = []
        var y = 0.0
        var index = 0
        while index < entries.count {
            let end = min(entries.count, index + columns)
            var rowHeight = 0.0
            for i in index..<end {
                let entry = entries[i]
                let prepared = tile(
                    entry.title, entry.detail, icon: entry.icon, tone: entry.tone, id: prefix + String(i),
                    in: Rect(Double(i - index) * (cellWidth + 4), y, cellWidth, 0))
                commands += prepared.commands
                links += prepared.links
                rowHeight = max(rowHeight, prepared.height)
            }
            y += rowHeight + 4
            index = end
        }
        return .init(width: width, height: max(0, y - 4), commands: commands, links: links)
    }
    private static func productPanel(width: Double, viewport: Double, coarse: Bool) -> UIMegaMenu.Content {
        let gridWidth = min(480, width)
        let grid = tileGrid(products, width: gridWidth, columns: viewport >= 640 ? 2 : 1, prefix: "product.")
        let promoWidth = min(200, width)
        let sideBySide = width >= 696
        let promoX = sideBySide ? gridWidth + 16 : 0
        let promoY = sideBySide ? 0 : grid.height + 16
        let promoHeight = max(180, sideBySide ? grid.height : 180)
        let promo = Rect(promoX, promoY, promoWidth, promoHeight)
        var commands = grid.commands
        var links = grid.links
        commands.append(.rounded(promo, 7, .accent))
        commands.append(.clipRounded(promo, 7))
        commands.append(.linearGradient(promo, .init(0, 0), .init(1, 1), [.init(0, .accent), .init(1, .syntaxString)]))
        commands.append(.unclip)
        let title = UIFeedbackText.lines("New: Flows 2.0", width: max(1, promoWidth - 24), size: 16, bold: true)
        let detail = UIFeedbackText.lines(
            "Branching, retries and live traces.", width: max(1, promoWidth - 24), size: 12)
        let total = Double(title.count) * 22 + Double(detail.count) * 17
        var list = DrawingList<ControlAction>(width: width, height: max(grid.height, promoY + promoHeight))
        UIFeedbackText.draw(
            title,
            in: Rect(promo.x + 12, promo.y + promo.height - 12 - total, promoWidth - 24, Double(title.count) * 22),
            size: 16, pitch: 22, ink: .onPrimary, bold: true, into: &list)
        UIFeedbackText.draw(
            detail,
            in: Rect(
                promo.x + 12, promo.y + promo.height - 12 - Double(detail.count) * 17, promoWidth - 24,
                Double(detail.count) * 17), size: 12, pitch: 17, ink: .onPrimary, opacity: 0.85, into: &list)
        commands += list.commands
        links.append(.init(id: "flows", label: "New: Flows 2.0", href: "#navigation", rect: promo))
        return .init(width: width, height: max(grid.height, promoY + promoHeight), commands: commands, links: links)
    }
    private static func solutionPanel(width: Double, coarse: Bool) -> UIMegaMenu.Content {
        // Keep the authored three150pt columns on desktop. In a constrained
        // native panel, stack complete categories rather than break link words.
        let stacked = width < 482
        let column = stacked ? max(0, width) : 150.0
        let groups = [("By team", teams), ("By size", sizes), ("By industry", industries)]
        var commands: [DrawCommand] = []
        var links: [UIMegaMenu.Link] = []
        var height = 0.0
        var nextY = 0.0
        for (index, group) in groups.enumerated() {
            let x = stacked ? 0 : Double(index) * (column + 16)
            let top = stacked ? nextY : 0
            commands.append(
                .styledText(
                    Rect(x, top, column, 18), [.init(group.0.uppercased(), .muted, style: .init(bold: true))], 11, false
                ))
            var y = top + 26
            for (row, label) in group.1.enumerated() {
                let lines = UIFeedbackText.lines(label, width: max(1, column), size: 13)
                let h = max(26, Double(lines.count) * 18 + 8)
                var list = DrawingList<ControlAction>(width: width, height: y + h)
                UIFeedbackText.draw(
                    lines, in: Rect(x, y + 4, column, h - 8), size: 13, pitch: 18, ink: .muted, into: &list)
                commands += list.commands
                links.append(
                    .init(
                        id: "solution.\(index).\(row)", label: label, href: "#navigation", rect: Rect(x, y, column, h)))
                y += h
            }
            height = max(height, y)
            nextY = y + 16
        }
        return .init(width: width, height: height, commands: commands, links: links)
    }
    private static func resourcePanel(width: Double, coarse: Bool) -> UIMegaMenu.Content {
        let entries: [(title: String, detail: String, icon: IconName, tone: Ink)] = [
            ("Guides", "Step-by-step tutorials", .note, .accent),
            ("Changelog", "What shipped this week", .process, .syntaxString),
            ("Community", "Ask and share", .person, .syntaxNumber),
        ]
        let grid = tileGrid(entries, width: min(300, width), columns: 1, prefix: "resource.")
        let sideBySide = width >= 516
        let x = sideBySide ? 316.0 : 0
        let y = sideBySide ? 6.0 : grid.height + 22
        let postWidth = min(200, width)
        var commands = grid.commands
        var links = grid.links
        var postY = y + 24
        commands.append(
            .styledText(Rect(x, y, postWidth, 18), [.init("LATEST POSTS", .muted, style: .init(bold: true))], 11, false)
        )
        for (index, label) in posts.enumerated() {
            let lines = UIFeedbackText.lines(label, width: max(1, postWidth), size: 13)
            let h = Double(lines.count) * 18 + 12
            var list = DrawingList<ControlAction>(width: width, height: postY + h)
            UIFeedbackText.draw(
                lines, in: Rect(x, postY + 6, postWidth, h - 12), size: 13, pitch: 18, ink: .muted, into: &list)
            commands += list.commands
            links.append(
                .init(id: "post.\(index)", label: label, href: "#navigation", rect: Rect(x, postY, postWidth, h)))
            postY += h
        }
        return .init(width: width, height: max(grid.height, postY), commands: commands, links: links)
    }
}

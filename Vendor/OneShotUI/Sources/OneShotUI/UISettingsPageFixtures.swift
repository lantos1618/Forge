import Foundation

/// Exact PagesSection.tsx settings fixture; theme application belongs to a host.
extension UISettingsPage {
    public static func demoSections(theme: String = "system") -> [Section] {
        [
            .init(
                "profile", "Profile", icon: .person, description: "How you appear to your team",
                rows: [
                    .init(
                        "name", "Display name",
                        description: "Shown on comments and mentions. Clear it to see a failed save.",
                        kind: .text(placeholder: ""), value: .string("Alex Lee")),
                    .init(
                        "pronouns", "Pronouns", description: "Optional", kind: .text(placeholder: "e.g. they/them"),
                        value: .string("")),
                    .init(
                        "online", "Show online status", description: "Others see when you are active", kind: .toggle,
                        value: .bool(true)),
                ]),
            .init(
                "notifications", "Notifications", icon: .bell, description: "Choose what reaches you, and where",
                rows: [
                    .init(
                        "mentions", "Mentions", description: "When someone @mentions you", kind: .toggle,
                        value: .bool(true)),
                    .init(
                        "digest", "Weekly digest", description: "Monday summary of activity", kind: .toggle,
                        value: .bool(false)),
                    .init(
                        "updates", "Product updates", description: "New features, at most monthly", kind: .toggle,
                        value: .bool(false)),
                ]),
            .init(
                "security", "Security", icon: .shield, description: "Keep your account safe",
                rows: [
                    .init(
                        "2fa", "Two-factor authentication", description: "Authenticator app enabled",
                        kind: .action("Manage")),
                    .init("passkeys", "Passkeys", description: "2 passkeys registered", kind: .action("Add passkey")),
                    .init("sessions", "Active sessions", description: "Zürich · London", kind: .action("Review")),
                ]),
            .init(
                "billing", "Billing", icon: .card, description: "Plan, invoices and payment method",
                rows: [
                    .init("plan", "Plan", description: "Pro · 5 seats · renews 1 Dec", kind: .action("Change plan")),
                    .init("card", "Payment method", description: "Visa ending 4242", kind: .action("Update")),
                    .init("invoices", "Invoices", description: "12 available", kind: .action("View all")),
                ]),
            .init(
                "appearance", "Appearance", icon: .sun, description: "Light or dark",
                rows: [
                    .init(
                        "theme", "Theme", description: "Applies to the whole library right away",
                        kind: .select([.init("system", "Match system"), .init("light", "Light"), .init("dark", "Dark")]
                        ), value: .string(theme))
                ]),
        ]
    }
}

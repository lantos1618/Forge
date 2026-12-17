import Foundation

/// Pinned OneShot v0.13 DataSection recipes. No generation occurs at module load;
/// the immutable 50k/12k source tables are generated once on first explicit use.
public enum UIDataGridFixtures {
    public static let statuses = ["Active", "Trial", "Churned", "Paused"]
    public static let plans = ["Free", "Pro", "Team", "Enterprise"]
    public static var columns: [UIDataGrid.Column] {
        [
            .init(key: "name", label: "Customer", width: 170), .init(key: "company", label: "Company", width: 140),
            .init(key: "plan", label: "Plan", width: 110, options: plans),
            .init(key: "status", label: "Status", width: 110, options: statuses, presentation: .statusBadge),
            .init(key: "country", label: "Country", width: 90),
            .init(key: "mrr", label: "MRR", width: 100, kind: .number, format: .currency("€")),
            .init(key: "seats", label: "Seats", width: 80, kind: .number),
            .init(key: "joined", label: "Joined", width: 120, kind: .date),
        ]
    }
    public static var bigColumns: [UIDataGrid.Column] {
        [.init(key: "id", label: "ID", width: 84, kind: .number, editable: false, format: .prefix("#"))] + columns
    }
    public static var basicRows: [UIDataGrid.Row] { basicCache }
    public static var bigRows: [UIDataGrid.Row] { bigCache }
    public static var serverRows: [UIDataGrid.Row] { serverCache }
    private static let basicCache = makeBasicRows()
    private static let bigCache = makeBigRows(count: 50_000)
    private static let serverCache = makeBigRows(count: 12_000)
    public static func basic(searchClock: (@Sendable () -> Double)? = nil) -> UIDataGrid {
        var o = UIDataGrid.Options()
        o.searchClock = searchClock
        o.filter = .init(children: [
            .condition(.init(id: "basic-status", field: "status", op: "is", value: "Active")),
            .condition(.init(id: "basic-mrr", field: "mrr", op: ">", value: "500")),
        ])
        o.sort = .init(key: "mrr", dir: -1)
        o.groupable = ["status", "plan", "country", "company"]
        o.label = "Customers"
        o.rowLabelField = "name"
        o.groupSummary = { rows in
            let mrr = rows.reduce(0.0) { $0 + ($1.values["mrr"]?.finiteNumber ?? 0) }
            let seats = rows.reduce(0.0) { $0 + ($1.values["seats"]?.finiteNumber ?? 0) }
            return "MRR €" + UIDataGrid.groupedNumber(mrr) + " · Seats " + UIDataGrid.groupedNumber(seats) + " · Avg €"
                + UIDataGrid.groupedNumber(rows.isEmpty ? 0 : floor(mrr / Double(rows.count) + 0.5))
        }
        return .init(columns: columns, rows: basicRows, options: o)
    }
    public static func big(searchClock: (@Sendable () -> Double)? = nil) -> UIDataGrid {
        var o = UIDataGrid.Options()
        o.searchClock = searchClock
        o.maxHeight = 440
        o.pinnedColumns = .init(left: ["id", "name"], right: ["mrr"])
        o.hiddenColumns = ["seats"]
        o.groupable = ["status", "plan", "country"]
        o.label = "Customers (50,000)"
        o.rowLabelField = "name"
        return .init(columns: bigColumns, rows: bigRows, options: o)
    }
    public static func server(at time: Double = 0, searchClock: (@Sendable () -> Double)? = nil) -> UIDataGridServer {
        .init(rows: serverRows, columns: bigColumns, at: time, searchClock: searchClock)
    }
    public struct Seeded: Sendable {
        var state: UInt32
        public init(seed: UInt32) { state = seed }
        public mutating func next() -> Double {
            state &+= 0x6d2b_79f5
            var t = (state ^ (state >> 15)) &* (1 | state)
            t = (t &+ ((t ^ (t >> 7)) &* (61 | t))) ^ t
            return Double(t ^ (t >> 14)) / 4_294_967_296
        }
    }
    public static func makeBigRows(count: Int) -> [UIDataGrid.Row] {
        guard count > 0 else { return [] }
        let first = [
            "Alex", "Bea", "Chris", "Dana", "Eli", "Fay", "Gus", "Hana", "Ivo", "Jo", "Kai", "Lea", "Mo", "Nia", "Oli",
            "Pia", "Quinn", "Rae", "Sam", "Tia",
        ]
        let last = [
            "Lee", "Kim", "Moe", "Ng", "Park", "Ito", "Roy", "Ali", "Berg", "Marsh", "Sun", "Brun", "Diaz", "Okafor",
            "Novak", "Silva", "Haas", "Costa", "Weber", "Lund",
        ]
        let companies = [
            "Northwind", "Quill Labs", "Arcwise", "Meridian", "Helix Bio", "Lumen", "Vertex", "Orbital", "Acme",
            "Globex", "Initech", "Umbrella", "Stark", "Wayne", "Tyrell", "Cyberdyne",
        ]
        let countries = ["CH", "GB", "DE", "US", "FR", "NL", "SE", "AU", "JP", "CA", "ES", "IT"]
        var random = Seeded(seed: 20_251_109)
        var out: [UIDataGrid.Row] = []
        out.reserveCapacity(count)
        for i in 0..<count {
            let name = first[Int(random.next() * 20)] + " " + last[Int(random.next() * 20)]
            let company = companies[Int(random.next() * 16)]
            let plan = plans[Int(random.next() * 4)]
            let status = statuses[Int(random.next() * 4)]
            let country = countries[Int(random.next() * 12)]
            let mrr = floor(random.next() * 9000 + 20 + 0.5)
            let seats = floor(random.next() * 400) + 1
            let month = Int(random.next() * 70)
            let day = Int(random.next() * 27) + 1
            out.append(
                customer(
                    id: i + 1, name: name, company: company, plan: plan, status: status, country: country, mrr: mrr,
                    seats: seats, date: .init(year: 2020 + month / 12, month: month % 12 + 1, day: day)))
        }
        return out
    }
    static func makeBasicRows() -> [UIDataGrid.Row] {
        let names = [
            "Alex Lee", "Bea Kim", "Chris Moe", "Dana Ng", "Eli Park", "Fay Ito", "Gus Roy", "Hana Ali", "Ivo Berg",
            "Jo Marsh", "Kai Sun", "Lea Brun",
        ]
        let companies = ["Northwind", "Quill Labs", "Arcwise", "Meridian", "Helix Bio", "Lumen", "Vertex", "Orbital"]
        let countries = ["CH", "GB", "DE", "US", "FR", "NL", "SE", "AU"]
        var random = Seeded(seed: 11)
        var out: [UIDataGrid.Row] = []
        for i in 0..<36 {
            let company = companies[Int(random.next() * 8)]
            let plan = plans[Int(random.next() * 4)]
            let status = statuses[Int(random.next() * 4)]
            let country = countries[Int(random.next() * 8)]
            let mrr = floor(random.next() * 4000 + 20 + 0.5)
            let seats = floor(random.next() * 80) + 1
            let month = Int(random.next() * 22)
            let day = Int(random.next() * 27) + 1
            out.append(
                customer(
                    id: i + 1, name: names[i % 12], company: company, plan: plan, status: status, country: country,
                    mrr: mrr, seats: seats, date: .init(year: 2025 + month / 12, month: month % 12 + 1, day: day)))
        }
        return out
    }
    static func customer(
        id: Int, name: String, company: String, plan: String, status: String, country: String, mrr: Double,
        seats: Double, date: UIDataGrid.CivilDate
    ) -> UIDataGrid.Row {
        .init(
            key: .number(Int64(id)),
            values: [
                "id": .number(Double(id)), "name": .text(name), "company": .text(company), "plan": .text(plan),
                "status": .text(status), "country": .text(country), "mrr": .number(mrr), "seats": .number(seats),
                "joined": .date(date),
            ], label: name)
    }
}

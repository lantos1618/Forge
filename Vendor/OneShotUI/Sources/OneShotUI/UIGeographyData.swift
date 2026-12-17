public enum UIGeographyData {
    public static let world: UIWorldMap.WorldData = {
        struct Raw: Decodable {
            let w, h: Double
            let countries: [[String]]
        }
        let raw = OneShotSharedData.decode(Raw.self, from: "world")
        return .init(
            width: raw.w, height: raw.h, countries: raw.countries.map { .init(id: $0[0], name: $0[1], path: $0[2]) })
    }()
    public static let land = OneShotSharedData.decode([Double].self, from: "land")
}

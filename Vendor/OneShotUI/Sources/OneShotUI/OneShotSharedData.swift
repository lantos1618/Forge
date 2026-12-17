import Foundation

extension OneShotSharedData {
    static func decode<Value: Decodable>(_ type: Value.Type, from name: String) -> Value {
        guard let url = Bundle.module.url(forResource: "shared-" + name, withExtension: "json") else {
            preconditionFailure("Missing OneShotUI shared data resource: \(name)")
        }
        return try! JSONDecoder().decode(type, from: Data(contentsOf: url))
    }
}

import Foundation

/// Literal local showcase address book from OneShot UI0.13.0 FormsSection.
/// Applications supply their own records; the component makes no provider calls.
public enum UIAddressAutocompleteFixtures {
    public static let addresses: [UIAddressAutocomplete.Record] = [
        .init(street: "Bahnhofstrasse 21", city: "Zürich", postcode: "8001", country: "Switzerland"),
        .init(street: "Bahnhofplatz 1", city: "Bern", postcode: "3011", country: "Switzerland"),
        .init(street: "Baker Street 221B", city: "London", postcode: "NW1 6XE", country: "United Kingdom"),
        .init(street: "Bankside 90", city: "London", postcode: "SE1 9JL", country: "United Kingdom"),
        .init(street: "Badenerstrasse 120", city: "Zürich", postcode: "8004", country: "Switzerland"),
        .init(street: "Bergmannstraße 5", city: "Berlin", postcode: "10961", country: "Germany"),
        .init(street: "Broadway 1500", city: "New York", postcode: "10036", country: "United States"),
        .init(street: "Bourke Street 330", city: "Melbourne", postcode: "3000", country: "Australia"),
        .init(street: "Victoria Street 12", city: "Douglas", postcode: "IM1 2LD", country: "Isle of Man"),
        .init(street: "Rue de Rivoli 99", city: "Paris", postcode: "75001", country: "France"),
    ]
    public static func make(id: String = "forms.address") -> UIAddressAutocomplete {
        .init(addresses: addresses, id: id)
    }
}

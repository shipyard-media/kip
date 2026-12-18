import Foundation

/// Decodes a value, or nil when that one element doesn't decode, so one entry a newer agent
/// writes differently doesn't hide the rest of a list.
struct Lenient<T: Decodable>: Decodable {
    var value: T?

    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

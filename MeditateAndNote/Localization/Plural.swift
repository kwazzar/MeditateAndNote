import Foundation

enum Plural {
    enum Category: String {
        case one, few, many, other
    }

    /// CLDR cardinal plural category for integer counts (en/uk/ru).
    static func category(count: Int, language: String) -> Category {
        let n = abs(count)
        switch language {
        case "uk", "ru":
            if n % 10 == 1 && n % 100 != 11 { return .one }
            if (2...4).contains(n % 10) && !(12...14).contains(n % 100) { return .few }
            if n % 10 == 0 || (5...9).contains(n % 10) || (11...14).contains(n % 100) { return .many }
            return .other
        default:
            return n == 1 ? .one : .other
        }
    }
}

import Foundation

extension DateFormatter {
    nonisolated(unsafe) private static var cache: [String: DateFormatter] = [:]
    nonisolated private static let cacheLock = NSLock()

    /// A shared formatter for a fixed `dateFormat`, built once. Creating a DateFormatter costs far more than
    /// using one, and views were building several on every redraw. Never mutate the returned formatter:
    /// it is shared app-wide. Need a time zone or locale? Make your own instead.
    nonisolated static func cached(_ format: String) -> DateFormatter {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let existing = cache[format] { return existing }
        let formatter = DateFormatter()
        formatter.dateFormat = format
        cache[format] = formatter
        return formatter
    }
}

extension ISO8601DateFormatter {
    /// Shared default ISO 8601 formatter. Never mutate it.
    nonisolated(unsafe) static let shared = ISO8601DateFormatter()
}

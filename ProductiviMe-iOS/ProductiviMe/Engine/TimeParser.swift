import Foundation

enum TimeParser {

    static func parse(_ timeStr: String) throws -> Int {
        let timeStr = timeStr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let colon = timeStr.lastIndex(of: ":") else {
            throw TimeError.badFormat
        }
        guard colon != timeStr.startIndex,
              timeStr.index(after: colon) != timeStr.endIndex else {
            throw TimeError.badFormat
        }
        let hourStr = String(timeStr[..<colon])
        let minStr  = String(timeStr[timeStr.index(after: colon)...])

        guard minStr.count == 2, hourStr.count <= 2 else {
            throw TimeError.badFormat
        }
        guard let hour = Int(hourStr), let mins = Int(minStr) else {
            throw TimeError.badFormat
        }
        if hour == 24 && mins == 0 { return 24 * 60 }

        guard hour >= 0, hour <= 23 else { throw TimeError.invalidHour }
        guard mins >= 0, mins <= 59 else { throw TimeError.invalidMinute }
        return hour * 60 + mins
    }

    /// The engine's own "H:MM" format. Use `display` for anything people read.
    static func toString(_ minutes: Int) -> String {
        String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    /// A time of day for people to read: "2:05 PM" in 12-hour time, "14:05" in 24-hour time.
    static func display(_ minutes: Int, uses24Hour: Bool) -> String {
        if uses24Hour { return toString(minutes) }
        let hour24 = (minutes / 60) % 24
        let hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12
        return String(format: "%d:%02d %@", hour12, minutes % 60, hour24 < 12 ? "AM" : "PM")
    }

    /// Reformats an engine "H:MM" string for people to read. Unreadable input is returned as is.
    static func display(_ time: String, uses24Hour: Bool) -> String {
        guard let minutes = try? parse(time) else { return time }
        return display(minutes, uses24Hour: uses24Hour)
    }

    /// "9:00 AM – 12:00 PM".
    static func displayRange(_ start: Int, _ end: Int, uses24Hour: Bool, separator: String = " – ") -> String {
        display(start, uses24Hour: uses24Hour) + separator + display(end, uses24Hour: uses24Hour)
    }

    enum TimeError: LocalizedError {
        case badFormat, invalidHour, invalidMinute
        var errorDescription: String? {
            switch self {
            case .badFormat:     return "Use format H:MM or HH:MM (e.g. 9:00 or 14:30)"
            case .invalidHour:   return "Hours must be between 0 and 23"
            case .invalidMinute: return "Minutes must be between 0 and 59"
            }
        }
    }
}

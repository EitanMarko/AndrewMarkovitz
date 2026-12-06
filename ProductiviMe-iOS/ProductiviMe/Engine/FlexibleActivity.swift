import Foundation

/// The part of the day a required activity must happen in, in minutes since midnight.
/// nil on an activity means any time within the day's hours.
struct TimeWindow: Codable, Hashable {
    var start: Int
    var end: Int
    var length: Int { end - start }
}

final class FlexibleActivity: Activity {
    let name: String
    let durationMinutes: Int
    let priority: Int?
    let isDoToday: Bool
    /// Required activities only. The scheduler keeps the activity inside it.
    let window: TimeWindow?
    private(set) var completed = false

    init(name: String, durationStr: String, value: Int?, mustDo: Bool = false, window: TimeWindow? = nil) throws {
        if !mustDo {
            guard let value, (1...10).contains(value) else { throw FlexError.invalidValue }
        }
        let duration = try TimeParser.parse(durationStr)
        guard duration > 0 else { throw FlexError.invalidDuration }
        let window = mustDo ? window : nil
        if let window {
            guard window.end > window.start else { throw FlexError.invalidWindow }
            guard window.length >= duration else { throw FlexError.windowTooShort }
        }
        self.window = window
        self.name = name
        durationMinutes = duration
        priority = mustDo ? nil : value
        isDoToday = mustDo
    }

    // Required activities are constraints, not inflated priority scores.
    var schedulingValue: Int { priority ?? 0 }
    var scoringValue: Int { priority ?? 1 }
    func markComplete() { completed = true }

    enum FlexError: LocalizedError {
        case invalidValue, invalidDuration, invalidWindow, windowTooShort
        var errorDescription: String? {
            switch self {
            case .invalidValue: return "Priority must be between 1 and 10"
            case .invalidDuration: return "Duration must be longer than 0 minutes"
            case .invalidWindow: return "\"Can be done between\" must end after it starts"
            case .windowTooShort: return "\"Can be done between\" must be at least as long as the activity"
            }
        }
    }
}

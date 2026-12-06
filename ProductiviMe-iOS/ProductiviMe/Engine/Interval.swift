import Foundation

struct Interval: Hashable {
    let start: Int        // minutes since midnight
    let end: Int
    let duration: Int
    let startStr: String
    let endStr: String

    init(startStr: String, endStr: String) throws {
        self.startStr = startStr
        self.endStr   = endStr
        self.start    = try TimeParser.parse(startStr)
        self.end      = try TimeParser.parse(endStr)
        guard self.end > self.start else {
            throw IntervalError.endBeforeStart
        }
        self.duration = self.end - self.start
    }

    enum IntervalError: LocalizedError {
        case endBeforeStart
        var errorDescription: String? {
            switch self {
            case .endBeforeStart:          return "End time must be later than start time"
            }
        }
    }
}

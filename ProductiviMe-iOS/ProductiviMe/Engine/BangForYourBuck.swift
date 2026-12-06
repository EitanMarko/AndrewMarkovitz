import Foundation

final class BangForYourBuck {
    private let dayStart: Int
    private let dayEnd: Int
    private var setActivities: [SetActivity] = []
    private var flexActivities: [FlexibleActivity] = []
    private var activityMap: [String: Activity] = [:]

    init(startTime: String, endTime: String) throws {
        dayStart = try TimeParser.parse(startTime)
        dayEnd = try TimeParser.parse(endTime)
        guard dayEnd > dayStart else { throw BFYBError.endBeforeStart }
    }

    func addActivity(_ activity: Activity) throws {
        guard activityMap[activity.name] == nil else { throw BFYBError.duplicateName(activity.name) }
        if let fixed = activity as? SetActivity {
            guard fixed.interval.start >= dayStart, fixed.interval.end <= dayEnd else {
                throw BFYBError.setActivityOutsideDay
            }
            guard !setActivities.contains(where: {
                fixed.interval.start < $0.interval.end && fixed.interval.end > $0.interval.start
            }) else { throw BFYBError.overlappingSetActivity }
            setActivities.append(fixed)
        } else if let flex = activity as? FlexibleActivity {
            guard flex.durationMinutes <= dayEnd - dayStart else { throw BFYBError.activityTooLong(flex.name) }
            if let window = flex.window {
                guard min(window.end, dayEnd) - max(window.start, dayStart) >= flex.durationMinutes else {
                    throw BFYBError.windowOutsideDay(flex.name)
                }
            }
            flexActivities.append(flex)
        }
        activityMap[activity.name] = activity
    }

    func generateSchedule() throws -> ScheduleResult {
        var free: [Interval] = []
        var cursor = dayStart
        for fixed in setActivities.sorted(by: { $0.interval.start < $1.interval.start }) {
            if fixed.interval.start > cursor {
                free.append(try Interval(startStr: TimeParser.toString(cursor), endStr: fixed.interval.startStr))
            }
            cursor = fixed.interval.end
        }
        if cursor < dayEnd {
            free.append(try Interval(startStr: TimeParser.toString(cursor), endStr: TimeParser.toString(dayEnd)))
        }
        let placements: [Placement]
        if flexActivities.count <= 14 {
            placements = try optimalAssignments(free: free)
        } else {
            placements = try largeAssignments(free: free)
        }
        return buildResult(placements: placements)
    }

    private typealias Placement = (activity: FlexibleActivity, start: Int)

    /// The earliest start and latest end `activity` may use inside `gap`. Only required
    /// activities with a "Can be done between" range are narrower than the gap.
    private func bounds(_ activity: FlexibleActivity, in gap: Interval) -> (release: Int, deadline: Int) {
        guard let window = activity.window else { return (gap.start, gap.end) }
        return (max(gap.start, window.start), min(gap.end, window.end))
    }

    /// For every subset (bitmask) of `items`, the earliest minute the whole subset can be
    /// finished inside `gap` while each item stays in its range, or Int.max if it can't.
    /// `last[mask]` is the item that goes last in that order. Finishing a set as early
    /// as possible is always best for whatever comes after it, so this is exact.
    private func earliestFinish(_ items: [FlexibleActivity], in gap: Interval) -> (finish: [Int], last: [Int]) {
        let stateCount = 1 << items.count
        let limits = items.map { bounds($0, in: gap) }
        var finish = [Int](repeating: .max, count: stateCount)
        var last = [Int](repeating: -1, count: stateCount)
        finish[0] = gap.start
        for mask in 1..<stateCount {
            var rest = mask
            while rest != 0 {
                let j = rest.trailingZeroBitCount
                rest &= rest - 1
                let before = finish[mask ^ (1 << j)]
                guard before != .max else { continue }
                let end = max(before, limits[j].release) + items[j].durationMinutes
                if end <= limits[j].deadline && end < finish[mask] {
                    finish[mask] = end
                    last[mask] = j
                }
            }
        }
        return (finish, last)
    }

    /// Start times for the subset `mask`, in the order found by `earliestFinish`.
    private func placements(_ items: [FlexibleActivity], mask: Int, in gap: Interval, last: [Int]) -> [Placement] {
        var sequence: [FlexibleActivity] = []
        var remaining = mask
        while remaining != 0 {
            let j = last[remaining]
            sequence.append(items[j])
            remaining ^= 1 << j
        }
        var cursor = gap.start
        return sequence.reversed().map { activity in
            let start = max(cursor, bounds(activity, in: gap).release)
            cursor = start + activity.durationMinutes
            return (activity, start)
        }
    }

    /// Orders `items` inside `gap`, or nil if they can't all fit in their ranges.
    /// Tries earliest-deadline-first, then an exact search for small groups.
    private func sequence(_ items: [FlexibleActivity], in gap: Interval) -> [Placement]? {
        var cursor = gap.start
        var result: [Placement] = []
        let ordered = items.sorted {
            let a = bounds($0, in: gap), b = bounds($1, in: gap)
            return a.deadline != b.deadline ? a.deadline < b.deadline : a.release < b.release
        }
        for activity in ordered {
            let limits = bounds(activity, in: gap)
            let start = max(cursor, limits.release)
            guard start + activity.durationMinutes <= limits.deadline else { result = []; break }
            result.append((activity, start))
            cursor = start + activity.durationMinutes
        }
        if result.count == items.count { return result }
        guard items.count <= 10 else { return nil }
        let exact = earliestFinish(items, in: gap)
        let all = (1 << items.count) - 1
        guard exact.finish[all] != .max else { return nil }
        return placements(items, mask: all, in: gap, last: exact.last)
    }

    /// Exact subset optimization for small daily selections. Every feasible final
    /// state must contain the complete required mask, regardless of priority.
    private func optimalAssignments(free: [Interval]) throws -> [Placement] {
        let count = flexActivities.count
        let stateCount = 1 << count
        var values = [Int](repeating: 0, count: stateCount)
        var requiredMask = 0
        for i in 0..<count where flexActivities[i].isDoToday { requiredMask |= 1 << i }
        for mask in 1..<stateCount {
            let bit = mask.trailingZeroBitCount
            values[mask] = values[mask ^ (1 << bit)] + flexActivities[bit].schedulingValue
        }
        let packing = free.map { earliestFinish(flexActivities, in: $0) }
        var feasible = [Bool](repeating: false, count: stateCount)
        feasible[0] = true
        var previous = [[Int]](repeating: [Int](repeating: -1, count: stateCount), count: free.count)
        for gap in free.indices {
            var next = feasible
            for used in 0..<stateCount where feasible[used] {
                var subset = (stateCount - 1) & ~used
                let available = subset
                while subset > 0 {
                    let combined = used | subset
                    if packing[gap].finish[subset] != .max && !next[combined] {
                        next[combined] = true
                        previous[gap][combined] = used
                    }
                    subset = (subset - 1) & available
                }
            }
            feasible = next
        }
        var best: Int?
        for mask in 0..<stateCount where feasible[mask] && (mask & requiredMask) == requiredMask {
            if best == nil || values[mask] > values[best!] { best = mask }
        }
        guard var mask = best else { throw BFYBError.requiredActivitiesDoNotFit }
        var result: [Placement] = []
        for gap in free.indices.reversed() {
            let before = previous[gap][mask]
            if before >= 0 {
                result += placements(flexActivities, mask: mask ^ before, in: free[gap], last: packing[gap].last)
                mask = before
            }
        }
        return result
    }

    /// Pack all required activities first using backtracking, then optimize optional
    /// choices within the free time that's left. The fallback never drops a requirement.
    private func largeAssignments(free: [Interval]) throws -> [Placement] {
        // Activities with a narrow "Can be done between" range go first; they have the fewest options.
        let required = flexActivities.filter(\.isDoToday).sorted {
            let slackA = ($0.window?.length ?? .max) - $0.durationMinutes
            let slackB = ($1.window?.length ?? .max) - $1.durationMinutes
            return slackA != slackB ? slackA < slackB : $0.durationMinutes > $1.durationMinutes
        }
        let windowed = required.contains { $0.window != nil }
        var groups = [[FlexibleActivity]](repeating: [], count: free.count)
        var failed: Set<String> = []
        func capacity(_ gap: Int) -> Int { free[gap].duration - groups[gap].reduce(0) { $0 + $1.durationMinutes } }
        guard required.reduce(0, { $0 + $1.durationMinutes }) <= free.reduce(0, { $0 + $1.duration }) else {
            throw BFYBError.requiredActivitiesDoNotFit
        }
        func place(_ index: Int) -> Bool {
            if index == required.count { return true }
            // Without ranges, gaps with the same room left are interchangeable.
            let key = "\(index):" + (windowed
                ? groups.map { $0.map(\.name).sorted().joined(separator: ",") }.joined(separator: "|")
                : free.indices.map(capacity).sorted().map(String.init).joined(separator: ","))
            if failed.contains(key) { return false }
            let activity = required[index]
            var triedCapacities: Set<Int> = []
            for gap in free.indices.sorted(by: { capacity($0) < capacity($1) }) {
                guard capacity(gap) >= activity.durationMinutes else { continue }
                if !windowed { guard triedCapacities.insert(capacity(gap)).inserted else { continue } }
                groups[gap].append(activity)
                if sequence(groups[gap], in: free[gap]) != nil && place(index + 1) { return true }
                groups[gap].removeLast()
            }
            failed.insert(key)
            return false
        }
        guard place(0) else { throw BFYBError.requiredActivitiesDoNotFit }
        var result: [Placement] = []
        var openings: [(start: Int, length: Int)] = []
        for gap in free.indices {
            var cursor = free[gap].start
            for placed in sequence(groups[gap], in: free[gap]) ?? [] {
                if placed.start > cursor { openings.append((cursor, placed.start - cursor)) }
                result.append(placed)
                cursor = placed.start + placed.activity.durationMinutes
            }
            if cursor < free[gap].end { openings.append((cursor, free[gap].end - cursor)) }
        }
        var optional = flexActivities.filter { !$0.isDoToday }
        for opening in openings.sorted(by: { $0.length < $1.length }) {
            guard !optional.isEmpty else { break }
            let capacity = opening.length
            var dp = [[Int]](repeating: [Int](repeating: 0, count: capacity + 1), count: optional.count + 1)
            for i in 1...optional.count {
                let weight = optional[i - 1].durationMinutes
                for c in 0...capacity {
                    dp[i][c] = dp[i - 1][c]
                    if weight <= c { dp[i][c] = max(dp[i][c], dp[i - 1][c - weight] + optional[i - 1].schedulingValue) }
                }
            }
            var c = capacity
            var chosen: [FlexibleActivity] = []
            for i in (1...optional.count).reversed() where dp[i][c] != dp[i - 1][c] {
                chosen.append(optional[i - 1])
                c -= optional[i - 1].durationMinutes
            }
            var cursor = opening.start
            for activity in chosen.reversed() {
                result.append((activity, cursor))
                cursor += activity.durationMinutes
            }
            let names = Set(chosen.map(\.name))
            optional.removeAll { names.contains($0.name) }
        }
        return result
    }

    private func buildResult(placements: [Placement]) -> ScheduleResult {
        var intervals = setActivities.map { fixed in
            ScheduleResult.ScheduledInterval(start: fixed.interval.startStr, end: fixed.interval.endStr,
                durationMinutes: fixed.durationMinutes, activities: [
                    .init(name: fixed.name, durationMinutes: fixed.durationMinutes, value: nil, isFixed: true)
                ])
        }
        var blocks = setActivities.map { ($0.interval.start, $0.interval.end) }
        var totalValue = 0
        for (activity, start) in placements {
            let end = start + activity.durationMinutes
            intervals.append(.init(start: TimeParser.toString(start), end: TimeParser.toString(end),
                durationMinutes: activity.durationMinutes, activities: [
                    .init(name: activity.name, durationMinutes: activity.durationMinutes, value: activity.priority)
                ]))
            blocks.append((start, end))
            totalValue += activity.priority ?? 0
        }
        // Free time between activities.
        var cursor = dayStart
        for block in blocks.sorted(by: { $0.0 < $1.0 }) {
            if block.0 > cursor {
                intervals.append(.init(start: TimeParser.toString(cursor), end: TimeParser.toString(block.0),
                                       durationMinutes: block.0 - cursor, activities: []))
            }
            cursor = max(cursor, block.1)
        }
        if cursor < dayEnd {
            intervals.append(.init(start: TimeParser.toString(cursor), end: TimeParser.toString(dayEnd),
                                   durationMinutes: dayEnd - cursor, activities: []))
        }
        intervals.sort { (try? TimeParser.parse($0.start)) ?? 0 < (try? TimeParser.parse($1.start)) ?? 0 }
        return ScheduleResult(intervals: intervals, totalValue: totalValue)
    }

    func completeActivity(name: String) throws {
        guard let activity = activityMap[name] else { throw BFYBError.activityNotFound(name) }
        activity.markComplete()
    }

    func isActivityCompleted(name: String) throws -> Bool {
        guard let activity = activityMap[name] else { throw BFYBError.activityNotFound(name) }
        return activity.completed
    }

    func getDayEffectiveness() -> Double {
        let total = activityMap.values.reduce(0) { $0 + $1.scoringValue }
        let done = activityMap.values.filter(\.completed).reduce(0) { $0 + $1.scoringValue }
        return total == 0 ? 0 : Double(done) / Double(total)
    }

    var allActivities: [Activity] { Array(activityMap.values) }

    enum BFYBError: LocalizedError {
        case endBeforeStart
        case duplicateName(String), activityTooLong(String)
        case setActivityOutsideDay, overlappingSetActivity, activityNotFound(String)
        case requiredActivitiesDoNotFit, windowOutsideDay(String)

        var errorDescription: String? {
            switch self {
            case .endBeforeStart: return "Day end time must be after start time"
            case .duplicateName(let name): return "Activity name already exists: \(name)"
            case .activityTooLong(let name): return "Activity \(name) is longer than the day"
            case .setActivityOutsideDay: return "Fixed activity must be within day hours"
            case .overlappingSetActivity: return "This activity overlaps with another fixed activity"
            case .activityNotFound(let name): return "No activity found: \(name)"
            case .windowOutsideDay(let name):
                return "\(name) doesn't fit in this day's hours between its \"Can be done between\" times"
            case .requiredActivitiesDoNotFit:
                return "All required activities cannot fit around your fixed activities. Adjust durations or day hours, or skip an activity for today."
            }
        }
    }
}

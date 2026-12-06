import SwiftUI

extension EnvironmentValues {
    /// Whether times of day use 24-hour time. Set from Settings at the app's root.
    @Entry var uses24HourTime = false
}

/// Scrollable hour/minute wheels bound to a total-minutes value, in 1-minute steps.
/// Times of day get an AM/PM wheel in 12-hour time; durations never do.
struct TimeWheelPicker: View {
    let title: String
    @Binding var minutes: Int
    var isDuration = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HourMinuteWheels(title: title, minutes: $minutes, isDuration: isDuration)
        }
    }
}

/// A start and end time side by side, e.g. "Can be done between 9:00 AM – 12:00 PM".
struct TimeRangeWheelPicker: View {
    let title: String
    @Binding var start: Int
    @Binding var end: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            HStack(spacing: 4) {
                HourMinuteWheels(title: "\(title) start", minutes: $start)
                Text("–").font(.headline)
                HourMinuteWheels(title: "\(title) end", minutes: $end)
            }
        }
    }
}

/// Hour and minute wheels bound to a total-minutes value, plus AM/PM for a
/// time of day in 12-hour time.
struct HourMinuteWheels: View {
    let title: String
    @Binding var minutes: Int
    var isDuration = false
    @Environment(\.uses24HourTime) private var uses24HourTime

    private var showsPeriod: Bool { !isDuration && !uses24HourTime }

    var body: some View {
        HStack(spacing: 0) {
            if showsPeriod {
                wheel("\(title) hours", selection: hour12) {
                    ForEach(1...12, id: \.self) { Text("\($0)").tag($0) }
                }
            } else {
                wheel("\(title) hours", selection: hour24) {
                    ForEach(0..<24, id: \.self) { Text("\($0)").tag($0) }
                }
            }

            Text(":")
                .font(.headline)

            wheel("\(title) minutes", selection: minute) {
                ForEach(0..<60, id: \.self) { Text(String(format: "%02d", $0)).tag($0) }
            }

            if showsPeriod {
                wheel("\(title) AM or PM", selection: isPM) {
                    Text("AM").tag(false)
                    Text("PM").tag(true)
                }
            }
        }
        .frame(height: 110)
    }

    private func wheel<Value: Hashable, Content: View>(_ label: String, selection: Binding<Value>,
                                                       @ViewBuilder content: () -> Content) -> some View {
        Picker(label, selection: selection, content: content)
            .pickerStyle(.wheel)
            .frame(maxWidth: .infinity)
            .clipped()
    }

    private var hour24: Binding<Int> {
        Binding(
            get: { minutes / 60 },
            set: { minutes = $0 * 60 + (minutes % 60) })
    }

    /// 1–12; keeps the current AM/PM.
    private var hour12: Binding<Int> {
        Binding(
            get: { let h = (minutes / 60) % 12; return h == 0 ? 12 : h },
            set: { minutes = (($0 % 12) + (isPM.wrappedValue ? 12 : 0)) * 60 + (minutes % 60) })
    }

    private var minute: Binding<Int> {
        Binding(
            get: { minutes % 60 },
            set: { minutes = (minutes / 60) * 60 + $0 })
    }

    private var isPM: Binding<Bool> {
        Binding(
            get: { (minutes / 60) % 24 >= 12 },
            set: { pm in
                let hour = (minutes / 60) % 24
                if pm && hour < 12 { minutes += 12 * 60 }
                if !pm && hour >= 12 { minutes -= 12 * 60 }
            })
    }
}

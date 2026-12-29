import SwiftUI

/// Edits a category's reminder schedule: how often, which days, and what times.
/// Used in Settings > Categories > a category.
struct ScheduleEditor: View {
    @Binding var schedule: ReviewSchedule

    private let maxTimes = 6

    var body: some View {
        Section {
            Picker("Remind me", selection: frequencyBinding) {
                ForEach(ReviewSchedule.Frequency.allCases) { frequency in
                    Text(frequency.label).tag(frequency)
                }
            }

            switch schedule.frequency {
            case .none:
                EmptyView()

            case .hourly:
                Picker("Every", selection: $schedule.everyHours) {
                    ForEach([1, 2, 3, 4, 6], id: \.self) { hours in
                        Text(hours == 1 ? "Hour" : "\(hours) hours").tag(hours)
                    }
                }
                DatePicker("From", selection: minutesBinding(\.windowStart), displayedComponents: .hourAndMinute)
                DatePicker("Until", selection: minutesBinding(\.windowEnd), displayedComponents: .hourAndMinute)
                WeekdayCircles(days: $schedule.weekdays)

            case .daily:
                WeekdayCircles(days: $schedule.weekdays)
                timesRows

            case .weekly:
                Picker("Every", selection: $schedule.everyWeeks) {
                    ForEach(1...4, id: \.self) { weeks in
                        Text(weeks == 1 ? "Week" : "\(weeks) weeks").tag(weeks)
                    }
                }
                WeekdayCircles(days: $schedule.weekdays)
                timesRows

            case .monthly:
                Picker("Every", selection: $schedule.everyMonths) {
                    ForEach([1, 2, 3, 6], id: \.self) { months in
                        Text(months == 1 ? "Month" : "\(months) months").tag(months)
                    }
                }
                Picker("On the", selection: $schedule.monthDay) {
                    ForEach(1...31, id: \.self) { day in
                        Text(ReviewSchedule.ordinal(day)).tag(day)
                    }
                }
                timesRows
            }
        } header: {
            Text("Reminders")
        } footer: {
            Text(footer)
        }
    }

    @ViewBuilder
    private var timesRows: some View {
        ForEach(schedule.times.indices, id: \.self) { index in
            HStack {
                DatePicker(schedule.times.count == 1 ? "Time" : "Time \(index + 1)",
                           selection: timeBinding(index), displayedComponents: .hourAndMinute)
                if schedule.times.count > 1 {
                    Button {
                        schedule.times.remove(at: index)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove this time")
                }
            }
        }
        if schedule.times.count < maxTimes {
            Button("Add a time", systemImage: "plus") {
                let latest = schedule.times.max() ?? 17 * 60
                schedule.times.append(min(latest + 60, 21 * 60))
            }
        }
    }

    private var footer: String {
        switch schedule.frequency {
        case .none:
            return "No notifications for this category. Its items still show on your desk and in your Today summary."
        case .hourly:
            return "\(schedule.summary). You're only notified when something here is waiting."
        default:
            return "\(schedule.summary). You're only notified when something here is waiting. Fewer reminders tend to work better."
        }
    }

    /// Switching frequency restarts "every N weeks/months" from today.
    private var frequencyBinding: Binding<ReviewSchedule.Frequency> {
        Binding(
            get: { schedule.frequency },
            set: { newValue in
                schedule.frequency = newValue
                schedule.anchor = Calendar.current.startOfDay(for: Date())
                if schedule.times.isEmpty { schedule.times = [18 * 60] }
                if schedule.weekdays.isEmpty { schedule.weekdays = Set(1...7) }
                if newValue == .weekly, schedule.weekdays.count == 7 {
                    // Weekly on every day would be daily; start with today's weekday.
                    schedule.weekdays = [Calendar.current.component(.weekday, from: Date())]
                }
            }
        )
    }

    private func timeBinding(_ index: Int) -> Binding<Date> {
        Binding(
            get: { Self.date(minutes: index < schedule.times.count ? schedule.times[index] : 0) },
            set: { newValue in
                guard index < schedule.times.count else { return }
                schedule.times[index] = Self.minutes(of: newValue)
            }
        )
    }

    private func minutesBinding(_ keyPath: WritableKeyPath<ReviewSchedule, Int>) -> Binding<Date> {
        Binding(
            get: { Self.date(minutes: schedule[keyPath: keyPath]) },
            set: { schedule[keyPath: keyPath] = Self.minutes(of: $0) }
        )
    }

    private static func date(minutes: Int) -> Date {
        Calendar.current.date(from: DateComponents(hour: minutes / 60, minute: minutes % 60)) ?? Date()
    }

    private static func minutes(of date: Date) -> Int {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }
}

/// Seven tappable day circles, S M T W T F S. At least one stays on.
struct WeekdayCircles: View {
    @Binding var days: Set<Int>

    var body: some View {
        HStack(spacing: 6) {
            ForEach(1...7, id: \.self) { weekday in
                let isOn = days.contains(weekday)
                Button {
                    toggle(weekday)
                } label: {
                    Text(Calendar.current.veryShortWeekdaySymbols[weekday - 1])
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(Color(.tertiarySystemFill)), in: Circle())
                        .foregroundStyle(isOn ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Calendar.current.weekdaySymbols[weekday - 1])
                .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }

    private func toggle(_ weekday: Int) {
        if days.contains(weekday) {
            guard days.count > 1 else { return }
            days.remove(weekday)
        } else {
            days.insert(weekday)
        }
    }
}

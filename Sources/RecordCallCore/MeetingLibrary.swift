import Foundation

/// Presentation of the meeting list: search, day headings, durations.
public enum MeetingLibrary {
    /// True if the search matches the title, the app or the transcript text.
    public static func matches(_ meeting: Meeting, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        func has(_ text: String) -> Bool {
            text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], locale: L10n.locale) != nil
        }
        return has(meeting.title) || has(meeting.appName ?? "") || meeting.segments.contains { has($0.text) }
    }

    /// "Today", "Yesterday", then the date written out in full.
    public static func dayTitle(for date: Date, now: Date, calendar: Calendar = .current) -> String {
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        if day == today { return tr("day.today") }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), day == yesterday { return tr("day.yesterday") }
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        formatter.setLocalizedDateFormatFromTemplate(sameYear ? "EEEEdMMMM" : "EEEEdMMMMyyyy")
        let text = formatter.string(from: date)
        return text.prefix(1).uppercased(with: L10n.locale) + text.dropFirst()
    }

    /// Short marker for a list: the time today, "Yesterday, 13:53", otherwise "Dec 24".
    public static func shortWhen(for date: Date, now: Date, calendar: Calendar = .current) -> String {
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        if day == today { return time(date, calendar: calendar) }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), day == yesterday {
            return tr("day.yesterdayAt", time(date, calendar: calendar))
        }
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("dMMM")
        return formatter.string(from: date)
    }

    /// The time, in the language's format: "13:53", "1:53 PM".
    public static func time(_ date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = L10n.locale
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// The full date and time: "December 31, 2026 at 13:53".
    public static func dateTime(_ date: Date, timeZone: TimeZone = .current, locale: Locale? = nil) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale ?? L10n.locale
        formatter.timeZone = timeZone
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    /// Duration of a meeting: "42 s", "42 min", "1 h 05".
    public static func duration(_ seconds: Int) -> String {
        if seconds < 60 { return tr("duration.seconds", seconds) }
        let minutes = Int((Double(seconds) / 60).rounded())
        return minutes < 60 ? tr("duration.minutes", minutes) : tr("duration.hours", minutes / 60, minutes % 60)
    }

    /// Position in the audio: "12:34", or "1:02:05" beyond one hour.
    public static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60)
            : String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// Playback speeds on offer, cycled through by a single button.
public enum PlaybackSpeed {
    public static let all: [Float] = [1, 1.5, 2]

    public static func next(after speed: Float) -> Float {
        guard let index = all.firstIndex(of: speed) else { return all[0] }
        return all[(index + 1) % all.count]
    }

    /// "1×", "1,5×" (or "1.5×" depending on the language), "2×"
    public static func label(_ speed: Float) -> String {
        speed.formatted(.number.precision(.fractionLength(0...1)).locale(L10n.locale)) + "×"
    }
}

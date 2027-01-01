import Foundation

/// Produces the contents of `transcription.md`.
public enum MarkdownRenderer {
    public static func render(
        _ meeting: Meeting,
        locale: Locale? = nil,
        timeZone: TimeZone = .current
    ) -> String {
        let date = MeetingLibrary.dateTime(meeting.startedAt, timeZone: timeZone, locale: locale)
        var lines = [
            "# \(meeting.title) — \(date) (\(duration(meeting.durationSeconds)))",
            "",
        ]
        if meeting.segments.isEmpty {
            lines.append(tr("transcript.empty"))
        } else {
            lines += meeting.segments.map { tr("transcript.line", timestamp($0.start), meeting.speakerName(for: $0), $0.text) }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func timestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60)
    }

    static func duration(_ seconds: Int) -> String {
        seconds < 60 ? tr("duration.underMinute") : MeetingLibrary.duration(seconds)
    }
}

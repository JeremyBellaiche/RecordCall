import Foundation

/// Produit le contenu de `transcription.md`.
public enum MarkdownRenderer {
    public static func render(
        _ meeting: Meeting,
        locale: Locale = Locale(identifier: "fr_FR"),
        timeZone: TimeZone = .current
    ) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = timeZone
        formatter.dateFormat = "d MMMM yyyy, HH'h'mm"

        var lines = [
            "# \(meeting.title) — \(formatter.string(from: meeting.startedAt)) (\(duration(meeting.durationSeconds)))",
            "",
        ]
        if meeting.segments.isEmpty {
            lines.append("(aucune parole détectée)")
        } else {
            lines += meeting.segments.map { "[\(timestamp($0.start))] \($0.speaker.rawValue) : \($0.text)" }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func timestamp(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return String(format: "%02d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60)
    }

    static func duration(_ seconds: Int) -> String {
        guard seconds >= 60 else { return "moins d'une minute" }
        let minutes = Int((Double(seconds) / 60).rounded())
        return minutes < 60 ? "\(minutes) min" : String(format: "%d h %02d", minutes / 60, minutes % 60)
    }
}

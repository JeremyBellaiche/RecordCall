import Foundation

/// Présentation de la liste des réunions : recherche, titres de jour, durées.
public enum MeetingLibrary {
    private static let french = Locale(identifier: "fr_FR")

    /// Vrai si la recherche correspond au titre, à l'app ou au texte de la transcription.
    public static func matches(_ meeting: Meeting, query: String) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return true }
        func has(_ text: String) -> Bool {
            text.range(of: needle, options: [.caseInsensitive, .diacriticInsensitive], locale: french) != nil
        }
        return has(meeting.title) || has(meeting.appName ?? "") || meeting.segments.contains { has($0.text) }
    }

    /// « Aujourd'hui », « Hier », puis la date en toutes lettres.
    public static func dayTitle(for date: Date, now: Date, calendar: Calendar = .current) -> String {
        let day = calendar.startOfDay(for: date)
        let today = calendar.startOfDay(for: now)
        if day == today { return "Aujourd'hui" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: today), day == yesterday { return "Hier" }
        let formatter = DateFormatter()
        formatter.locale = french
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        formatter.dateFormat = sameYear ? "EEEE d MMMM" : "EEEE d MMMM yyyy"
        let text = formatter.string(from: date)
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    /// Position dans l'audio : « 12:34 », ou « 1:02:05 » au-delà d'une heure.
    public static func clock(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        return total >= 3600
            ? String(format: "%d:%02d:%02d", total / 3600, total % 3600 / 60, total % 60)
            : String(format: "%02d:%02d", total / 60, total % 60)
    }
}

/// Vitesses d'écoute proposées, parcourues en boucle par un même bouton.
public enum PlaybackSpeed {
    public static let all: [Float] = [1, 1.5, 2]

    public static func next(after speed: Float) -> Float {
        guard let index = all.firstIndex(of: speed) else { return all[0] }
        return all[(index + 1) % all.count]
    }

    /// « 1× », « 1,5× », « 2× »
    public static func label(_ speed: Float) -> String {
        let text = speed == speed.rounded() ? String(Int(speed)) : String(speed).replacingOccurrences(of: ".", with: ",")
        return text + "×"
    }
}

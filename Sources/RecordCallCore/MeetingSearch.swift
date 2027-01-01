import Foundation

/// Search by words, for assistants: a model sends several keywords rather than an exact
/// phrase, so every word must appear somewhere in the meeting, in any order.
public enum MeetingSearch {
    public struct Hit: Equatable, Sendable {
        public let meeting: Meeting
        /// The first segments that contain at least one of the words.
        public let excerpts: [Segment]
    }

    /// The query split on whitespace, empty parts dropped.
    public static func terms(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Meetings where every term appears in the title, the app name or some segment text
    /// (case- and diacritic-insensitive), in the order given, at most `limit`.
    public static func search(_ meetings: [Meeting], query: String, limit: Int, excerptLimit: Int = 5) -> [Hit] {
        let terms = terms(query)
        guard !terms.isEmpty, limit > 0 else { return [] }
        var hits: [Hit] = []
        for meeting in meetings {
            let heading = [meeting.title, meeting.appName ?? ""]
            let everyTermAppears = terms.allSatisfy { term in
                heading.contains { contains($0, term) } || meeting.segments.contains { contains($0.text, term) }
            }
            guard everyTermAppears else { continue }
            let excerpts = meeting.segments.lazy
                .filter { segment in terms.contains { contains(segment.text, $0) } }
                .prefix(max(0, excerptLimit))
            hits.append(Hit(meeting: meeting, excerpts: Array(excerpts)))
            if hits.count == limit { break }
        }
        return hits
    }

    private static func contains(_ text: String, _ term: String) -> Bool {
        text.range(of: term, options: [.caseInsensitive, .diacriticInsensitive], locale: L10n.locale) != nil
    }
}

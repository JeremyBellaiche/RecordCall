import Foundation

/// An app that holds the microphone, mapped back to its owning app.
public struct AudioProcess: Hashable, Sendable, Codable {
    public let bundleID: String
    public let name: String

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }

    private static let shortNames: [String: String] = [
        "com.microsoft.teams2": "Teams",
        "us.zoom.xos": "Zoom",
        "com.tinyspeck.slackmacgap": "Slack",
    ]

    /// Short name used in a meeting's title and folder name.
    public var shortName: String {
        Self.shortNames[bundleID] ?? name
    }
}

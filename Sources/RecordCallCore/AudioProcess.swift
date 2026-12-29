import Foundation

/// Une app qui tient le micro, ramenée à son app propriétaire.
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

    /// Nom court utilisé dans le titre et le nom de dossier d'une réunion.
    public var shortName: String {
        Self.shortNames[bundleID] ?? name
    }
}

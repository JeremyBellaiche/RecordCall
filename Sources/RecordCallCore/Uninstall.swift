import Foundation

/// What a complete uninstall moves to the Trash. The preferences and the macOS permissions
/// are not files of ours: they are cleared by `cleanupScript`, once the app has quit.
public struct UninstallPlan: Equatable, Sendable {
    /// Existing items, in the order they go to the Trash: the app itself comes last.
    public let items: [URL]

    /// - Parameters:
    ///   - appBundle: the running app; left alone when it is not a `.app` (bare binary of a local build).
    ///   - library: the user's `~/Library`.
    ///   - meetingsFolders: the folders whose meetings go too; empty to keep the meetings.
    public init(bundleID: String, appBundle: URL, library: URL, meetingsFolders: [URL] = [], fileManager: FileManager = .default) {
        var candidates = [
            "Application Support/RecordCall",
            "Caches/\(bundleID)",
            "HTTPStorages/\(bundleID)",
            "HTTPStorages/\(bundleID).binarycookies",
            "Saved Application State/\(bundleID).savedState",
            "WebKit/\(bundleID)",
        ].map { library.appendingPathComponent($0) }
        var seen = Set<String>()
        for folder in meetingsFolders where seen.insert(folder.standardizedFileURL.path).inserted {
            candidates += Self.meetings(in: folder, fileManager: fileManager)
        }
        if appBundle.pathExtension == "app" { candidates.append(appBundle) }
        items = candidates.filter { fileManager.fileExists(atPath: $0.path) }
    }

    /// The folder itself when it holds nothing but meetings; otherwise only its meetings:
    /// the user may have picked a folder they also use for something else (Documents, say).
    private static func meetings(in folder: URL, fileManager: FileManager) -> [URL] {
        let children = ((try? fileManager.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent != ".DS_Store" }
        let meetings = children.filter {
            fileManager.fileExists(atPath: $0.appendingPathComponent(MeetingStore.meetingFileName).path)
        }
        if meetings.isEmpty { return [] }
        return meetings.count == children.count ? [folder] : meetings.sorted { $0.path < $1.path }
    }

    /// Shell script that waits for the app to quit, then forgets its preferences and its
    /// permissions (microphone, computer audio). Done afterwards because a quitting app
    /// still writes its preferences; the file is removed too, since an emptied domain can
    /// leave an empty one behind. Nil if the identifier is not one we would hand to a shell.
    public static func cleanupScript(bundleID: String, pid: Int32) -> String? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: ".-"))
        guard !bundleID.isEmpty, bundleID.unicodeScalars.allSatisfy(allowed.contains) else { return nil }
        return """
        while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
        /usr/bin/defaults delete \(bundleID) >/dev/null 2>&1
        /bin/rm -f "$HOME/Library/Preferences/\(bundleID).plist"
        /usr/bin/tccutil reset All \(bundleID) >/dev/null 2>&1
        exit 0
        """
    }
}

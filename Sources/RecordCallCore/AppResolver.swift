import Foundation

/// Maps an audio process (often a "helper") back to the app the user knows.
public enum AppResolver {
    /// Path of the outermost `.app` that contains the executable, if there is one.
    public static func owningAppPath(executablePath: String) -> String? {
        var prefix: [String] = []
        for component in executablePath.split(separator: "/") {
            prefix.append(String(component))
            if component.hasSuffix(".app") {
                return "/" + prefix.joined(separator: "/")
            }
        }
        return nil
    }

    /// System processes that work on behalf of a known app.
    public static func knownOwner(ofBundleID bundleID: String) -> AudioProcess? {
        switch bundleID {
        case "com.apple.WebKit.GPU":
            return AudioProcess(bundleID: "com.apple.Safari", name: "Safari")
        default:
            return nil
        }
    }
}

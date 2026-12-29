import Foundation

/// Ramène un processus audio (souvent un « helper ») à l'app que l'utilisateur connaît.
public enum AppResolver {
    /// Chemin du `.app` le plus externe qui contient l'exécutable, s'il y en a un.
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

    /// Processus système qui travaillent pour le compte d'une app connue.
    public static func knownOwner(ofBundleID bundleID: String) -> AudioProcess? {
        switch bundleID {
        case "com.apple.WebKit.GPU":
            return AudioProcess(bundleID: "com.apple.Safari", name: "Safari")
        default:
            return nil
        }
    }
}

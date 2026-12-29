import AppKit
import RecordCallCore

// Diagnostic : `RecordCall --dump-mic` affiche les apps qui utilisent le micro, puis quitte.
if CommandLine.arguments.contains("--dump-mic") {
    let snapshot = MicActivityMonitor.currentSnapshot()
    if snapshot.isEmpty {
        print("Aucune app n'utilise le micro.")
    }
    for process in snapshot.sorted(by: { $0.bundleID < $1.bundleID }) {
        print("\(process.name)\t\(process.bundleID)")
    }
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

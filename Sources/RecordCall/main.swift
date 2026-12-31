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

// Diagnostic : `RecordCall --transcribe-test <micro> <système>` transcrit deux fichiers audio.
if let index = CommandLine.arguments.firstIndex(of: "--transcribe-test"), CommandLine.arguments.count > index + 2 {
    let mic = CommandLine.arguments[index + 1]
    let system = CommandLine.arguments[index + 2]
    Task {
        exit(await Diagnostics.transcribeTest(micFile: mic, systemFile: system))
    }
    RunLoop.main.run()
}

// Diagnostic : `RecordCall --record-test <secondes> <journal>` capte micro + son système.
if let index = CommandLine.arguments.firstIndex(of: "--record-test"), CommandLine.arguments.count > index + 2 {
    let seconds = Double(CommandLine.arguments[index + 1]) ?? 5
    let log = CommandLine.arguments[index + 2]
    Task {
        exit(await Diagnostics.recordTest(seconds: seconds, logPath: log))
    }
    RunLoop.main.run()
}

// Diagnostic : `RecordCall --webhook-test <url>` envoie la charge utile d'essai.
if let index = CommandLine.arguments.firstIndex(of: "--webhook-test"), CommandLine.arguments.count > index + 1 {
    let url = CommandLine.arguments[index + 1]
    Task {
        exit(await Diagnostics.webhookTest(url: url))
    }
    RunLoop.main.run()
}

// Diagnostic : `RecordCall --render-ui <dossier des réunions> <sortie>` dessine l'interface dans des PNG.
if let index = CommandLine.arguments.firstIndex(of: "--render-ui"), CommandLine.arguments.count > index + 2 {
    let preview = NSApplication.shared
    preview.setActivationPolicy(.accessory)
    let code = MainActor.assumeIsolated {
        UIPreview.run(meetingsFolder: CommandLine.arguments[index + 1], output: CommandLine.arguments[index + 2])
    }
    exit(code)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

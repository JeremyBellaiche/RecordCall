import AppKit
import RecordCallCore

// The diagnostic commands below exist only in debug builds, or in a build made with
// RECORDCALL_DIAGNOSTICS=1 scripts/build-app.sh. A released app must not offer them: any
// program could launch it with these flags and use the permissions it was granted
// (microphone, computer audio, meetings folder) without the user seeing anything.
#if DEBUG || RECORDCALL_DIAGNOSTICS
// Diagnostic: `RecordCall --dump-mic` prints the apps using the microphone, then quits.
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

// Diagnostic: `RecordCall --transcribe-test <mic> <system>` transcribes two audio files.
if let index = CommandLine.arguments.firstIndex(of: "--transcribe-test"), CommandLine.arguments.count > index + 2 {
    let mic = CommandLine.arguments[index + 1]
    let system = CommandLine.arguments[index + 2]
    Task {
        exit(await Diagnostics.transcribeTest(micFile: mic, systemFile: system))
    }
    RunLoop.main.run()
}

// Diagnostic: `RecordCall --record-test <seconds> <log>` captures mic + system sound.
if let index = CommandLine.arguments.firstIndex(of: "--record-test"), CommandLine.arguments.count > index + 2 {
    let seconds = Double(CommandLine.arguments[index + 1]) ?? 5
    let log = CommandLine.arguments[index + 2]
    Task {
        exit(await Diagnostics.recordTest(seconds: seconds, logPath: log))
    }
    RunLoop.main.run()
}

// Diagnostic: `RecordCall --live-test <mic> <system> [model]` replays two audio files through the live mode.
if let index = CommandLine.arguments.firstIndex(of: "--live-test"), CommandLine.arguments.count > index + 2 {
    let mic = CommandLine.arguments[index + 1]
    let system = CommandLine.arguments[index + 2]
    let model = CommandLine.arguments.count > index + 3 ? CommandLine.arguments[index + 3] : nil
    Task { @MainActor in
        exit(await Diagnostics.liveTest(micFile: mic, systemFile: system, modelID: model))
    }
    RunLoop.main.run()
}

// Diagnostic: `RecordCall --suggest-test <transcript.json> [apple | ollama:<model>]` prints the replies suggested along a written call.
if let index = CommandLine.arguments.firstIndex(of: "--suggest-test"), CommandLine.arguments.count > index + 1 {
    let path = CommandLine.arguments[index + 1]
    // Optional: "apple" (default) or "ollama:<model>".
    let model = CommandLine.arguments.count > index + 2 ? CommandLine.arguments[index + 2] : "apple"
    Task {
        exit(await Diagnostics.suggestTest(transcriptFile: path, model: SuggestionModelChoice(rawValue: model)))
    }
    RunLoop.main.run()
}

// Diagnostic: `RecordCall --webhook-test <url>` sends the test payload.
if let index = CommandLine.arguments.firstIndex(of: "--webhook-test"), CommandLine.arguments.count > index + 1 {
    let url = CommandLine.arguments[index + 1]
    Task {
        exit(await Diagnostics.webhookTest(url: url))
    }
    RunLoop.main.run()
}

// Diagnostic: `RecordCall --render-ui <meetings folder> <output>` draws the interface into PNGs.
if let index = CommandLine.arguments.firstIndex(of: "--render-ui"), CommandLine.arguments.count > index + 2 {
    let preview = NSApplication.shared
    preview.setActivationPolicy(.accessory)
    let code = MainActor.assumeIsolated {
        UIPreview.run(meetingsFolder: CommandLine.arguments[index + 1], output: CommandLine.arguments[index + 2])
    }
    exit(code)
}
#endif

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()

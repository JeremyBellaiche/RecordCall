# RecordCall

[![Downloads](https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2FJeremyBellaiche%2FRecordCall%2Fbadges%2Fdownloads.json&cacheSeconds=3600)](https://github.com/JeremyBellaiche/RecordCall/releases)

A macOS menu bar app that notices when a call starts (Teams, Google Meet, Zoom, Slack, or any app that takes the microphone), offers to record it, and transcribes it on your Mac. Audio never leaves the machine. Optionally, the finished transcript is sent to a webhook.

<img src="docs/images/main-window-home.png" alt="RecordCall home screen: a recording lamp standing in a concrete room, the current state, a record button, a search field, the latest meetings and a floating dock" width="820">

<img src="docs/images/main-window-meeting.png" alt="A meeting in RecordCall: the list of meetings on the left, the audio player and timestamped transcript on the right" width="820">

> [!NOTE]
> The interface follows the system language: English, French, German, Spanish, Italian, Portuguese (Brazil), Dutch, Japanese, Korean and Simplified Chinese. Transcription works in any language Whisper supports; the language is detected automatically, or you can set any of its 99 languages yourself.

## Features

- **Call detection**: when an app holds the microphone for 5 seconds, RecordCall offers to record. Nothing is recorded until you accept.
- **Two tracks**: your microphone and the computer's audio are captured separately, so the transcript can tell you ("Moi") apart from everyone else ("Autres").
- **Local transcription** with [WhisperKit](https://github.com/argmaxinc/WhisperKit). Models are downloaded once, then everything runs offline.
- **Plain files**: each meeting is a folder with a Markdown transcript, an audio file and a JSON file.
- **Main window**: a home screen with the current state and a record button, search across meetings, audio player (1×, 1.5×, 2×), transcript you can click to jump in the audio. The interface is always dark.
- **Webhook**: send each transcript as JSON to the tool of your choice.

## Install

Requires macOS 15 or later on an Apple Silicon Mac.

1. Download [**RecordCall.dmg**](https://github.com/JeremyBellaiche/RecordCall/releases/latest/download/RecordCall.dmg).
2. Open it and drag RecordCall to Applications.
3. Launch RecordCall. The build is not notarized by Apple yet, so macOS blocks the first launch: open System Settings > Privacy & Security and click "Open Anyway".

Every push to `main` publishes a new build on the [releases page](https://github.com/JeremyBellaiche/RecordCall/releases).

Notarized builds update themselves: once a day RecordCall checks for a newer release, downloads it, and installs it when it is idle, never during a recording or a transcription. You can turn this off in Réglages > Mises à jour. Builds that are not notarized do not update themselves, and after you install a new one by hand macOS may ask for the microphone and audio capture permissions again.

## Build from source

You need the Xcode Command Line Tools (`xcode-select --install`). Xcode itself is not needed.

```bash
git clone https://github.com/JeremyBellaiche/RecordCall.git
cd RecordCall
scripts/build-app.sh       # produces build/RecordCall.app
open build/RecordCall.app
```

The first build downloads and compiles WhisperKit, which takes a few minutes. The first transcription downloads the selected model (about 1.5 GB for the default one).

RecordCall lives in the menu bar. Its icon opens a panel with the current state, a record button and the latest meetings. "Ouvrir RecordCall" opens the main window; the Dock icon only appears while that window is open.

<img src="docs/images/menu-bar-call-detected.png" alt="Menu bar panel while a call is detected, with a Record button" width="300"> <img src="docs/images/menu-bar-recording.png" alt="Menu bar panel during a recording, with a Stop button" width="300">

## How it works

1. An app uses the microphone for 5 seconds. A notification and a small floating window say "Réunion détectée" with three choices: record, ignore, or always ignore this app.
2. Recording captures two tracks: your microphone and the computer's audio. The menu bar icon turns red.
3. Recording stops 10 seconds after the app releases the microphone, or when you click "Arrêter" in the menu.
4. Transcription runs in the background. A notification tells you when it is ready.

While a call is in progress, the menu also offers to record it, and "Start a recording" starts a manual recording at any time.

Each meeting gets its own folder, by default in `~/Documents/Meetings` (the folder takes the name of your language, such as `Réunions` in French):

```
2026-12-29 14h30 Teams/
  transcription.md    timestamped text, "Moi" / "Autres"
  audio.m4a           stereo: microphone on the left, computer audio on the right
  meeting.json        id, status and segments (used to re-transcribe and by the webhook)
```

## Settings

Main window > Réglages, in the dock at the bottom.

| Setting | Values |
| --- | --- |
| Meetings folder | Any folder; `~/Documents/Meetings` by default, named in your language |
| Transcription model | `small` (500 MB, fastest), `large-v3-turbo` (1.5 GB, default), `large-v3` (3 GB, most accurate) |
| Language | Automatic detection, or any of the 99 languages Whisper supports |
| Webhook | URL that receives each transcript |
| Ignored apps | Apps that never trigger a recording prompt |
| Launch at login | On or off |
| Updates | Automatic by default, with a button to check on demand (notarized builds only) |

Models are stored in `~/Library/Application Support/RecordCall/Models`.

## Permissions

macOS asks for notifications on first launch, then for microphone access and computer audio capture on the first recording.

`scripts/build-app.sh` signs the app with the first "Apple Development" identity in your keychain. Without one, the app is signed ad hoc and macOS may ask for these permissions again after every rebuild. To choose the identity yourself:

```bash
RECORDCALL_SIGN_ID="Name of your certificate" scripts/build-app.sh
```

## Webhook

When a URL is set (`https`, or `http` to `localhost`), every successful transcription is sent as a JSON `POST`. Audio is never sent. A failed delivery is retried twice, with a 30-second timeout per attempt.

```json
{
  "schema_version": 1,
  "id": "6f9619ff-8b86-d011-b42d-00c04fc964ff",
  "test": false,
  "title": "Réunion Teams",
  "app": "Microsoft Teams",
  "started_at": "2026-12-29T14:30:00+01:00",
  "duration_seconds": 2520,
  "language": "fr",
  "segments": [{ "start": 4.0, "end": 8.2, "speaker": "Moi", "text": "Bonjour à tous…" }],
  "markdown": "# Réunion Teams — …"
}
```

`id` stays the same when a meeting is re-transcribed or sent again. `test` is `true` for the "send a test" button in the settings.

## Privacy and consent

- Recording and transcription happen on your Mac. The only network traffic is the model download, the daily check for a new version (notarized builds only) and, if you set one, the webhook.
- Recording a call can require the consent of the other participants, depending on where you and they are. Telling them is your responsibility.

## Known limitations

- **Echo without headphones**: the microphone picks up the other participants from the speakers, so the same sentence can appear under both "Moi" and "Autres".
- **Muted in the call app**: RecordCall reads the microphone directly. What you say while muted in the call is still recorded, transcribed and, if the webhook is on, sent.
- **False positives**: a voice message or a recording in another app also triggers the prompt.
- **Mixed languages**: the language is detected once per track.

## Development

```bash
scripts/test.sh            # unit tests (logic and audio files, no microphone needed)
scripts/build-app.sh       # release build, assembled into build/RecordCall.app
scripts/package-dmg.sh     # wraps the app into build/RecordCall.dmg
scripts/make-appcast.sh <download URL prefix>   # writes build/appcast.xml, the update feed for that disk image
```

GitHub Actions runs the tests on every pull request. On `main`, it then builds the app and publishes the disk image as a release (`.github/workflows/ci.yml`). [docs/RELEASING.md](docs/RELEASING.md) explains the release process and how to set up Apple signing and notarization.

The downloads badge at the top counts `RecordCall.dmg` only, across all releases. A daily workflow (`.github/workflows/downloads.yml`) writes the total to `downloads.json` on the `badges` branch.

The release job reads these repository secrets, all optional:

| Secrets | Effect |
| --- | --- |
| `MACOS_CERTIFICATE_P12`, `MACOS_CERTIFICATE_PASSWORD` | Signs with a Developer ID certificate instead of ad hoc |
| `NOTARY_APPLE_ID`, `NOTARY_TEAM_ID`, `NOTARY_PASSWORD` | Notarizes the disk image |
| `SPARKLE_PRIVATE_KEY` | With all of the above, publishes `appcast.xml`, the [Sparkle](https://sparkle-project.org) feed installed copies update from |

The public half of the Sparkle key is `SUPublicEDKey` in `Resources/Info.plist`. A build only looks for updates when `RECORDCALL_FEED_URL` was set at build time, which the release job does for notarized builds: local builds never update themselves.

The code is a Swift package with three targets:

| Target | Role |
| --- | --- |
| `RecordCallCore` | Pure logic on top of Foundation: call detection state machine, meeting storage, transcript merging, webhook |
| `RecordCallAudio` | Audio files with AVFoundation, without capture |
| `RecordCall` | The app: menu bar, windows, Core Audio capture, WhisperKit |

The binary also accepts a few diagnostic commands:

```bash
BIN=build/RecordCall.app/Contents/MacOS/RecordCall
$BIN --render-ui <meetings folder> <output folder>   # renders the interface to PNG files
$BIN --dump-mic                                      # apps using the microphone right now
$BIN --transcribe-test mic.wav system.wav            # runs two files through the whole transcription chain
$BIN --webhook-test https://example.com/hook         # sends the test payload
open -n build/RecordCall.app --args --record-test 10 /tmp/test.log   # captures 10 s and writes the result
open -n build/RecordCall.app --args --show-settings                  # opens the settings at launch
```

## Contributing

Issues and pull requests are welcome. Before opening a pull request, run `scripts/test.sh` and add tests for any change to `RecordCallCore` or `RecordCallAudio`. To add or fix a translation, edit `Sources/RecordCallCore/Resources/<language>.lproj/Localizable.strings`: every language must have the same keys, which the tests check. Code comments are in French for now; commit messages, issues and pull requests are in English.

## License

[MIT](LICENSE)

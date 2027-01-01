# RecordCall

**Your calls, recorded and transcribed on your Mac. Nothing leaves the machine.**

RecordCall sits in the menu bar, notices when a call starts (Teams, Google Meet, Zoom, Slack, or any app that takes the microphone) and offers to record it. When the call ends you get a timestamped transcript that says who said what: no bot joining the meeting, no account, no cloud.

[![Download RecordCall for macOS](https://img.shields.io/badge/Download_for_macOS-RecordCall.dmg-111111?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/JeremyBellaiche/RecordCall/releases/latest/download/RecordCall.dmg)

[![Downloads](https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2FJeremyBellaiche%2FRecordCall%2Fbadges%2Fdownloads.json&cacheSeconds=3600)](https://github.com/JeremyBellaiche/RecordCall/releases)

Free and open source · macOS 15 or later on Apple Silicon · signed and notarized by Apple · updates itself

<img src="docs/images/main-window-home.png" alt="RecordCall home screen: a recording lamp standing in a concrete room, the current state, a record button, a search field, the latest meetings and a floating dock" width="820">

<img src="docs/images/main-window-meeting.png" alt="A meeting in RecordCall: the list of meetings on the left, the audio player and timestamped transcript on the right" width="820">

## Install in a minute

1. [**Download RecordCall.dmg**](https://github.com/JeremyBellaiche/RecordCall/releases/latest/download/RecordCall.dmg).
2. Open it and drag RecordCall to Applications.
3. Launch RecordCall. It opens on a short checklist of the macOS permissions it needs, each with a button to grant it.

That's it: join your next call and RecordCall offers to record it. The first transcription downloads the speech model once (1.5 GB by default); after that everything runs offline.

Stuck on a permission, or want the details on updates and uninstalling? See the [installation guide](https://github.com/JeremyBellaiche/RecordCall/wiki/Installation).

## How it works

1. An app uses the microphone for 5 seconds. A notification and a small floating window say "Meeting detected" with three choices: record, ignore, or always ignore this app. Nothing is recorded until you accept.
2. Recording captures two tracks: your microphone and the computer's audio. The menu bar icon turns red.
3. Recording stops 10 seconds after the app releases the microphone, or when you click Stop.
4. Transcription runs in the background. A notification tells you when it is ready.

"Start a recording", in the menu bar panel and on the home screen, starts a recording at any time, call or not.

<img src="docs/images/menu-bar-call-detected.png" alt="Menu bar panel while a call is detected, with a Record button" width="300"> <img src="docs/images/menu-bar-recording.png" alt="Menu bar panel during a recording, with a Stop button" width="300">

RecordCall lives in the menu bar. Its icon opens a panel with the current state, a record button and the latest meetings. "Open RecordCall" opens the main window; the Dock icon only appears while that window is open.

## Features

- **Local transcription** with [WhisperKit](https://github.com/argmaxinc/WhisperKit). Models are downloaded once, then everything runs offline. The language is detected automatically, or you can set any of Whisper's 99 languages yourself.
- **Who said what**: your microphone and the computer's audio are separate tracks, so the transcript tells "Me" apart from "Others". When several people speak on the other side, their voices are told apart too: "Person 1", "Person 2"…
- **Speakerphone friendly**: without headphones, the others' voice that comes back into your microphone is subtracted before transcription, so it is not attributed to you.
- **Plain files**: each meeting is a folder with a Markdown transcript, an audio file and a JSON file.
- **Main window**: search across meetings, audio player (1×, 1.5×, 2×), and a transcript you can click to jump in the audio.
- **Webhook**: send each transcript as JSON to the tool of your choice.
- **In your language**: the interface follows the system language: English, French, German, Spanish, Italian, Portuguese (Brazil), Dutch, Japanese, Korean and Simplified Chinese.

## Your meetings on disk

Each meeting gets its own folder, by default in `~/Documents/Meetings` (the folder takes the name of your language, such as `Réunions` in French):

```
2026-12-29 14h30 Teams/
  transcription.md    timestamped text, one line per turn
  audio.m4a           stereo: microphone on the left, computer audio on the right
  meeting.json        id, status and segments (used to re-transcribe and by the webhook)
```

Deleting a meeting in the app moves its folder to the Trash.

## Settings

Main window > Settings, in the dock at the bottom (⌘,).

| Section | What you set there |
| --- | --- |
| General | Meetings folder, launch at login, automatic updates and a button to check on demand |
| Transcription | Model: `small` (500 MB, fastest), `large-v3-turbo` (1.5 GB, default) or `large-v3` (3 GB, most accurate). Language: automatic, or one of 99 |
| Webhook | URL that receives each transcript, with a "Send a test" button |
| Ignored apps | Apps that never trigger a recording prompt: drop an app from the Finder, or pick one |
| Permissions | The state of each macOS permission and a button to fix it |

## Keyboard shortcuts

| Shortcut | Action |
| --- | --- |
| ⌘1, ⌘2, ⌘3 | Home, Meetings, Settings |
| ⌘, | Settings |
| ⌘F | Search meetings |
| Esc | Clear the search, then go back to Home |
| Return | On Home: start, accept or stop a recording |
| Space | In a meeting: play or pause |
| ⇧⌘C | Copy the transcript |
| ⌘R | Transcribe again |
| ⌫ | Delete the meeting (asks first) |

## Webhook

When a URL is set (`https`, or `http` to `localhost`), every successful transcription is sent as a JSON `POST`. Audio is never sent. A failed delivery is retried twice, with a 30-second timeout per attempt; after that, "Resend to webhook" on the meeting sends it again.

```json
{
  "schema_version": 1,
  "id": "6f9619ff-8b86-d011-b42d-00c04fc964ff",
  "test": false,
  "title": "Teams meeting",
  "app": "Microsoft Teams",
  "started_at": "2026-12-29T14:30:00+01:00",
  "duration_seconds": 2520,
  "language": "en",
  "segments": [
    { "start": 4.0, "end": 8.2, "speaker": "Moi", "text": "Hello everyone…" },
    { "start": 8.9, "end": 12.4, "speaker": "Autres", "voice": 2, "text": "Hi, can you hear me?" }
  ],
  "markdown": "# Teams meeting — …"
}
```

- `speaker` is always `"Moi"` (you) or `"Autres"` (everyone else), whatever the interface language. `title` and `markdown` are in the interface language.
- `voice` is only present when several voices were told apart on the other side: 1, 2, 3… in order of first speaking.
- `app` and `language` can be `null` (manual recording, no speech).
- `id` stays the same when a meeting is transcribed again or resent. `test` is `true` for the "Send a test" button.

## Privacy and consent

- Recording and transcription happen on your Mac. The only network traffic is the download of the models, the daily check for a new version and, if you set one, the webhook.
- Recording a call can require the consent of the other participants, depending on where you and they are. Telling them is your responsibility.

## Known limitations

- **Headphones still work best**: on speakerphone the echo of the others is removed from your track, but a sentence can occasionally slip through under both "Me" and "Others".
- **Muted in the call app**: RecordCall reads the microphone directly. What you say while muted in the call is still recorded, transcribed and, if the webhook is on, sent.
- **False positives**: a voice message or a recording in another app also triggers the prompt. "Always ignore this app" silences it for good.
- **Mixed languages**: the language is detected once per track.
- **Voices are numbered, not named**: "Person 2" in one meeting is not the same person in the next.

## Try it on your next call

[**Download RecordCall.dmg**](https://github.com/JeremyBellaiche/RecordCall/releases/latest/download/RecordCall.dmg), drag it to Applications, and join a call. If it is not for you, uninstalling is moving the app to the Trash: your meetings stay as plain files. The [installation guide](https://github.com/JeremyBellaiche/RecordCall/wiki/Installation) has the details.

## Build from source

You need the Xcode Command Line Tools (`xcode-select --install`). Xcode itself is not needed.

```bash
git clone https://github.com/JeremyBellaiche/RecordCall.git
cd RecordCall
scripts/build-app.sh       # produces build/RecordCall.app
open build/RecordCall.app
```

The first build downloads and compiles WhisperKit, which takes a few minutes. The script signs the app with the first "Apple Development" identity in your keychain; without one, the app is signed ad hoc and macOS asks for the permissions again after every rebuild. To choose the identity yourself:

```bash
RECORDCALL_SIGN_ID="Name of your certificate" scripts/build-app.sh
```

A local build never updates itself.

## Development

```bash
scripts/test.sh            # unit tests (logic and audio files, no microphone needed)
scripts/build-app.sh       # release build, assembled into build/RecordCall.app
scripts/package-dmg.sh     # wraps the app into build/RecordCall.dmg
scripts/make-appcast.sh <download URL prefix>   # writes build/appcast.xml, the update feed for that disk image
```

The code is a Swift package with three targets:

| Target | Role |
| --- | --- |
| `RecordCallCore` | Pure logic on top of Foundation: call detection state machine, meeting storage, transcript merging, echo removal, webhook |
| `RecordCallAudio` | Audio files with AVFoundation, without capture |
| `RecordCall` | The app: menu bar, windows, Core Audio capture, WhisperKit |

GitHub Actions runs the tests on every pull request. On `main`, it then builds the app, signs and notarizes it, and publishes the disk image as a release (`.github/workflows/ci.yml`). [docs/RELEASING.md](docs/RELEASING.md) explains the release process, the repository secrets it reads, and how to set up Apple signing, notarization and the [Sparkle](https://sparkle-project.org) update feed for a fork.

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

Issues and pull requests are welcome. Before opening a pull request, run `scripts/test.sh` and add tests for any change to `RecordCallCore` or `RecordCallAudio`. To add or fix a translation, edit `Sources/RecordCallCore/Resources/<language>.lproj/Localizable.strings`: every language must have the same keys, which the tests check. Code comments, commit messages, issues and pull requests are in English.

## License

[MIT](LICENSE)

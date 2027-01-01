# RecordCall

**Your calls, recorded and transcribed on your Mac. Nothing leaves the machine unless you send it.**

RecordCall sits in the menu bar, notices when a call starts (Teams, Meet, Zoom, Slack…) and offers to record it. When the call ends, you get a transcript that says who said what.

**New:** AI agents (Claude, ChatGPT, Claude Code, Antigravity, Cursor, Gemini…) can now access your calls. Connect them in one click from Settings > AI assistants, then ask them what was said.

[![Download RecordCall for macOS](https://img.shields.io/badge/Download_for_macOS-RecordCall.dmg-111111?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/JeremyBellaiche/RecordCall/releases/latest/download/RecordCall.dmg)

[![Downloads](https://img.shields.io/endpoint?url=https%3A%2F%2Fraw.githubusercontent.com%2FJeremyBellaiche%2FRecordCall%2Fbadges%2Fdownloads.json&cacheSeconds=3600)](https://github.com/JeremyBellaiche/RecordCall/releases)

Free and open source · macOS 15+ on Apple Silicon · notarized by Apple

<img src="docs/images/main-window-meeting.png" alt="A meeting in RecordCall: the list of meetings on the left, the audio player and timestamped transcript on the right" width="820">

## Install

1. [**Download RecordCall.dmg**](https://github.com/JeremyBellaiche/RecordCall/releases/latest/download/RecordCall.dmg).
2. Open it and drag RecordCall to Applications.
3. Launch it and grant the permissions it lists.

Then join a call: RecordCall offers to record it. Need help? See the [installation guide](https://github.com/JeremyBellaiche/RecordCall/wiki/Installation).

## What you get

- **No bot, no account, no cloud**: recording and transcription run on your Mac.
- **Who said what**: you, and each voice on the other side.
- **Plain files**: a Markdown transcript and an audio file per meeting, in a folder of your choice.
- **Optional webhook**: send each transcript to the tool of your choice.
- **Optional AI assistants**: let Claude, ChatGPT, Claude Code, Antigravity, Cursor, Gemini CLI, Windsurf, LM Studio, VS Code or any other local MCP client list, search and read your transcripts, from Settings > AI assistants. Read-only. An assistant you connect sends what it reads to its maker; the audio never leaves your Mac.
- **Live suggestions (beta)**: during a recording, a floating panel shows the transcript as it comes and suggests replies, with Apple Intelligence's on-device model. Off by default; requires macOS 26 or later with Apple Intelligence turned on.

Recording a call can require the other participants' consent, depending on where you and they are. Telling them is your responsibility.

## Learn more

- [Installation guide](https://github.com/JeremyBellaiche/RecordCall/wiki/Installation): permissions, updates, uninstalling, troubleshooting
- [Using RecordCall](https://github.com/JeremyBellaiche/RecordCall/wiki/Using-RecordCall): settings, keyboard shortcuts, known limitations
- [AI assistants](https://github.com/JeremyBellaiche/RecordCall/wiki/AI-assistants): connect Claude, ChatGPT and others, what they can read
- [Webhook](https://github.com/JeremyBellaiche/RecordCall/wiki/Webhook): the JSON payload
- [Development](https://github.com/JeremyBellaiche/RecordCall/wiki/Development): build from source and contribute

[MIT](LICENSE) license.

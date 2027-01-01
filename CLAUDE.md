# RecordCall

macOS menu bar app (macOS 15+, Apple Silicon) that detects calls, records them and transcribes
them on the Mac. Nothing leaves the machine, except the optional webhook the user sets up.
Public, open source repository: github.com/JeremyBellaiche/RecordCall.

## Layout

SwiftPM package, no Xcode project.

- `Sources/RecordCallCore`: pure logic, Foundation only. Anything that can be decided without
  the system goes here, with tests.
- `Sources/RecordCallAudio`: audio files (AVFoundation), no capture, testable without a microphone.
- `Sources/RecordCall`: the app itself (AppKit/SwiftUI, capture, WhisperKit, Sparkle). No tests.
- `Sources/RecordCallCore/Resources/*.lproj`: the translations (en, fr, de, es, it, nl, pt-BR,
  ja, ko, zh-Hans). A new user-facing string gets a key in every language.
- `scripts/`: build, packaging and asset generation. `docs/RELEASING.md`: the release pipeline.

## Commands

- Tests: `scripts/test.sh` (not bare `swift test`: the script pins the language to French, which
  the assertions compare against, and loads the Swift Testing plugin). Arguments go through,
  e.g. `scripts/test.sh --filter WebhookTests`.
- App: `scripts/build-app.sh` writes `build/RecordCall.app`.
- Local diagnostics: `RECORDCALL_DIAGNOSTICS=1 scripts/build-app.sh` keeps the commands
  `--render-ui`, `--record-test`, `--transcribe-test`, `--live-test`, `--suggest-test`, `--webhook-test` and `--dump-mic`
  (see `Sources/RecordCall/main.swift`).
- UI check: `build/RecordCall.app/Contents/MacOS/RecordCall --render-ui <meetings folder> <output folder>`
  draws the main window and the menu bar panel into PNGs, in dark and in light. Look at them
  instead of assuming a UI change looks right.
- Disk image: `scripts/package-dmg.sh`, after the build.

## Swift conventions

- `RecordCallCore` compiles in Swift 6 mode: its public types are `Sendable`, and the compiler
  enforces it. `RecordCallAudio` and `RecordCall` are in Swift 5 mode.
- Tests use Swift Testing (`@Test`, `#expect`), not XCTest.
- Every user-facing text goes through `tr("key", ...)` (`L10n.swift`), never a literal string.
  Values written to files or sent to the webhook (`Speaker`, `MeetingStatus` raw values) are
  not translated.
- Logic that does not need the system is written in `RecordCallCore` and tested there, rather
  than inside a view or a controller.

## Compatibility

Installed copies update themselves, over the files of the previous version. Three formats are
read by something other than today's code:

- **Meetings on disk**: one folder per meeting, described by `meeting.json`, with its Markdown
  transcript and audio. A new field is optional and decodes when absent; no field is renamed or
  removed; a meeting written by an older version must still open.
- **Settings** in `UserDefaults` (`AppSettings`): keep the existing keys and their meaning. A
  setting that changes shape reads the old value.
- **Webhook payload** (`WebhookPayload`), documented in the wiki and consumed by the users' own
  tools: fields are only ever added, never renamed, removed or retyped, and an absent value goes
  out as `null`. A change that breaks this needs a new `schemaVersion` and the user's agreement.

Each of these changes comes with a test that reads the old form.

## Generated files

These are outputs. Change the script, run it, and commit the script and its result together;
never retouch the result by hand.

- `Sources/RecordCallCore/Resources/room.jpg` and `room-light.jpg`: `python3 scripts/render-room.py`
  and `... --light`. The script prints the floor line: `ConcreteRoom.floorLine` in `Theme.swift`
  must match it.
- `Resources/AppIcon.icns`: `swift scripts/make-icon.swift <out.iconset>`, then `iconutil -c icns`.
- `Resources/dmg-background.tiff`: `swift scripts/make-dmg-background.swift`.
- `Resources/dmg-DS_Store`: `scripts/make-dmg-layout.sh`. It drives Finder and opens a window:
  ask before running it. Its icon positions must match the ones in `make-dmg-background.swift`.
- `docs/images/*.png`: the README screenshots, rendered with `--render-ui` in English. Render
  them again when the screen they show changes.

## Design

- The identity is the concrete room: a rendered room behind the window, glass panels, the
  record orb standing on the floor. New screens belong in that room; they do not bring a
  style of their own.
- `Theme.swift` is the only source of colours, sizes and shared components (`Theme.ink`,
  `Theme.secondary`, `GlassButtonStyle`, `Pill`...). No colour literal in a view: add a named
  colour to `Theme` if one is missing.
- Every colour has a dark and a light value (`Theme.adaptive`). Check both appearances:
  `--render-ui` writes each screen twice.
- Lists and groups are drawn by the app, without the system selection blue or the stock
  grouped-form look.
- Red (`Theme.record`) means recording, and nothing else.

## Versions

- The version is `major.minor` from `Resources/Info.plist` plus the CI run number, computed by
  the workflow. Never set the third figure or `CFBundleVersion` by hand.
- Changing `major.minor` in `Info.plist` is the user's decision.
- No tag and no GitHub release by hand: the workflow creates both.

## Done means

- `scripts/test.sh` passes, and the new logic has tests.
- For a UI change: rendered with `--render-ui` and looked at, in dark and in light.
- For a new text: present in the ten languages.
- The summary says what could not be verified from here, which is usually what needs a real
  call: detection, microphone and system audio capture, the macOS permission prompts, an
  update installing over the previous version.

## Branches

- `main` is the release branch: **every push to `main` that touches code publishes a GitHub
  release, and installed copies update themselves from it within a day.** Never push to `main`,
  and never merge into it, without being asked.
- Changes to `**.md`, `docs/**` and `LICENSE` alone do not trigger a release.
- A small fix can be committed on `main` directly. A feature, or anything that takes more than
  a few commits, gets its own branch, named after what it does (`auto-updates`,
  `rename-speakers`).
- Merge into `main` with a merge commit (`git merge --no-ff`), so that the feature stays
  visible in the history. Run `scripts/test.sh` on the result before calling it done.
- `badges` belongs to the "Downloads badge" workflow, which force-pushes it every day. Leave it alone.
- No force push and no history rewrite on a pushed branch without being asked.

## Worktrees

- Feature work that runs next to something else goes in a worktree under `.claude/worktrees/<name>`,
  on a branch named `worktree-<name>`. The folder is ignored by git.
- Other sessions may be working in the existing worktrees. Do not edit, commit in, remove or
  unlock a worktree this session did not create, and do not delete its branch.
- The main checkout often holds uncommitted work in progress. Never stash, reset, restore or
  clean files you did not change; stage by path (`git add <file>`), never `git add -A`.
- Each worktree has its own `.build`: the first build there is a full one.
- Once a worktree's branch is merged, offer to remove the worktree and the branch; do it only
  after a yes.

## Commits

- Commit each coherent step as you go, without waiting to be asked. Pushing is a separate
  decision, and it is the user's.
- Messages in English, one line, `Area: what changes for the user` (`Settings: only a downloaded
  model can be selected`). No `Claude-Session` or `Co-Authored-By` line.
- `[skip ci]` only for a change that must not produce a release and would otherwise.
- Code, comments and documentation are in English.

## Security

The product's promise is that recordings stay on the Mac. Treat it as an invariant.

- No new network call. The only ones are the model download (WhisperKit), the update feed
  (Sparkle), the user's webhook, and Ollama on this Mac (`127.0.0.1` only) when the user picks
  one of its models for the live suggestions. No telemetry, no analytics, no crash reporting.
- The webhook carries the transcript, never the audio, and only goes to `https` (or `http` to
  localhost): keep `WebhookURL` as the single gate.
- Never log or print the content of a transcript, a recording's path with its title, or a
  webhook URL.
- No secret in the repository: signing certificate, notarization credentials and the Sparkle
  private key live in GitHub secrets and the keychain only. `SUPublicEDKey` in
  `Resources/Info.plist` is public and must not change: installed copies would refuse every update.
- `Resources/RecordCall.entitlements`, the usage descriptions in `Info.plist`, the signing
  steps of `scripts/build-app.sh` and `.github/workflows/` decide what the app may do and what
  gets shipped. Change them only when the task is about them, and say so in the summary.
- Workflows keep `permissions: contents: read` by default; a job asks for what it needs.
- The diagnostic commands stay behind `RECORDCALL_DIAGNOSTICS` and out of distributed builds.
- A new dependency is a decision for the user: ask first. The app links WhisperKit and Sparkle,
  nothing else.
- A vulnerability is reported privately (see `SECURITY.md`), never in a public issue, commit
  message or pull request.
- The repository is public: no personal data, real meeting content or real names in code, tests,
  fixtures or screenshots.

## Testing on this Mac

- Do not run `tccutil reset`, the uninstaller, or anything that deletes the user's meetings,
  models or settings, outside a temporary folder.
- An ad hoc signed build makes macOS ask for the permissions again. Prefer the tests and
  `--render-ui` to launching the app when they answer the question.

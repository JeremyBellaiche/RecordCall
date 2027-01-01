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
  `--render-ui`, `--record-test`, `--transcribe-test`, `--webhook-test` and `--dump-mic`
  (see `Sources/RecordCall/main.swift`). Use `--render-ui` to check a UI change on a picture
  instead of assuming it looks right.
- Disk image: `scripts/package-dmg.sh`, after the build.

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
  (Sparkle) and the user's webhook. No telemetry, no analytics, no crash reporting.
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

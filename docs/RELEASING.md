# Releasing RecordCall

How the app gets from this repository to a download link, and how to set up Apple signing so that it opens without a Gatekeeper warning.

## How a release is made

The workflow in `.github/workflows/ci.yml` does everything. On every push to `main` that changes something other than documentation, it:

1. runs the tests (`scripts/test.sh`);
2. builds the app (`scripts/build-app.sh`) and wraps it in a disk image (`scripts/package-dmg.sh`);
3. signs and notarizes it, if the secrets described below exist;
4. publishes a GitHub release named `v0.1.N` with `RecordCall.dmg` attached, where `N` is the workflow run number;
5. deletes all but the last five releases. Their tags stay.

The download link in the README, `releases/latest/download/RecordCall.dmg`, always points to the newest release.

To change the first two numbers of the version, edit `CFBundleShortVersionString` in `Resources/Info.plist` (for example `0.2.0` gives releases `v0.2.N`).

To rebuild without a new commit, run the workflow by hand: Actions > CI > Run workflow, or `gh workflow run ci.yml --ref main`.

## Publishing the repository for the first time

```bash
gh repo create JeremyBellaiche/RecordCall --public --source . --remote origin
git push -u origin main
```

The push starts the first build. Follow it with `gh run watch`, then check the result on the releases page.

## Without Apple signing

With no secrets configured, the workflow still publishes a release. The app is signed ad hoc and not notarized, which has two consequences for users:

- macOS blocks the first launch. They have to open System Settings > Privacy & Security and click "Open Anyway".
- Every update has a different signature, so macOS asks for the microphone and audio capture permissions again.

## Setting up signing and notarization

This removes both problems above. It requires a paid [Apple Developer Program](https://developer.apple.com/programs/) membership. An "Apple Development" certificate is not enough: distribution outside the App Store needs a "Developer ID Application" certificate.

### 1. Create the Developer ID certificate

Only the Account Holder of the developer team can do this.

1. Open Keychain Access > Certificate Assistant > Request a Certificate From a Certificate Authority. Enter your email, choose "Saved to disk", and save the `.certSigningRequest` file.
2. Go to <https://developer.apple.com/account/resources/certificates/add>, choose "Developer ID Application" and upload that file.
3. Download the `.cer` file and double-click it to add it to your keychain.

### 2. Export it as a .p12 file

1. In Keychain Access, open the "My Certificates" category of the login keychain.
2. Right-click "Developer ID Application: Your Name (TEAMID)" and choose Export.
3. Save it as `certificate.p12` and choose a password. That password becomes the `MACOS_CERTIFICATE_PASSWORD` secret.

Keep this file out of the repository, and delete it once the secrets are set.

### 3. Create an app-specific password for notarization

1. Sign in at <https://account.apple.com>.
2. Go to Sign-In and Security > App-Specific Passwords and create one named, for example, "RecordCall notarization".
3. Copy the password (`xxxx-xxxx-xxxx-xxxx`). It becomes the `NOTARY_PASSWORD` secret.

### 4. Find your Team ID

It is the 10-character code shown under Membership details at <https://developer.apple.com/account>, and in parentheses at the end of the certificate name.

### 5. Add the secrets to the repository

| Secret | Value |
| --- | --- |
| `MACOS_CERTIFICATE_P12` | The `.p12` file, base64-encoded |
| `MACOS_CERTIFICATE_PASSWORD` | The password chosen when exporting the `.p12` |
| `NOTARY_APPLE_ID` | The Apple ID email of the developer account |
| `NOTARY_TEAM_ID` | The Team ID |
| `NOTARY_PASSWORD` | The app-specific password |

From the repository folder:

```bash
base64 -i certificate.p12 | gh secret set MACOS_CERTIFICATE_P12
gh secret set MACOS_CERTIFICATE_PASSWORD
gh secret set NOTARY_APPLE_ID
gh secret set NOTARY_TEAM_ID
gh secret set NOTARY_PASSWORD
```

Each of the last four commands asks for the value, so it never appears in your shell history. The same can be done in the browser under Settings > Secrets and variables > Actions.

### 6. Run a build and check it

```bash
gh workflow run ci.yml --ref main
gh run watch
```

The "Import the Developer ID certificate" and "Notarize" steps should now run instead of being skipped. Then download the new `RecordCall.dmg` and check it:

```bash
spctl -a -t open --context context:primary-signature -v RecordCall.dmg
xcrun stapler validate RecordCall.dmg
```

The first command should answer "accepted" with "source=Notarized Developer ID".

Once that works, users no longer need the "Open Anyway" step on first launch: keep the install instructions in the README and the wiki in line with that.

## Automatic updates

Installed copies update themselves with [Sparkle](https://sparkle-project.org). This only applies to notarized releases: an ad hoc signature changes with every build, and macOS would ask for the permissions again after each update.

- The public half of the Sparkle key is `SUPublicEDKey` in `Resources/Info.plist`. The private half is the `SPARKLE_PRIVATE_KEY` repository secret.
- When the five signing secrets and `SPARKLE_PRIVATE_KEY` are all set, the workflow builds the app with `RECORDCALL_FEED_URL` pointing to `releases/latest/download/appcast.xml`, runs `scripts/make-appcast.sh` and attaches `appcast.xml` to the release next to the disk image.
- A build only looks for updates when `RECORDCALL_FEED_URL` was set at build time, so local builds never update themselves.

A fork needs its own key pair. After a first `scripts/build-app.sh`, Sparkle's tools are in `.build/artifacts/sparkle/Sparkle/bin`: `generate_keys` creates the pair in your keychain and prints the public key to put in `Info.plist`, and `generate_keys -x <file>` exports the private key to store as the secret.

## The disk image window

`RecordCall.dmg` opens on a picture of the app's concrete room, with RecordCall on the left, the Applications folder on the right and an arrow between them. Two files in `Resources` make that window, and `scripts/package-dmg.sh` copies both into every disk image, so CI needs nothing more:

- `dmg-background.tiff` is the picture, at 1x and 2x. `swift scripts/make-dmg-background.swift` draws it again from `room.jpg`.
- `dmg-DS_Store` holds the window size, the icon size and the two icon positions. `scripts/make-dmg-layout.sh` records it again by driving Finder, which opens a window for a few seconds. Run it on a Mac, never in CI.

The icon positions are written in both scripts and must stay the same in each. After changing them, run the two scripts in that order, open the disk image made by `scripts/package-dmg.sh` to check it, and commit the two files.

Finder writes the icon names in white in the dark appearance and in black in the light one, so the floor under the icons stays a middle gray that both can be read on.

## Downloads badge

The badge at the top of the README counts `RecordCall.dmg` only, across all releases. A workflow (`.github/workflows/downloads.yml`), run every day and after each release, writes the total to `downloads.json` on the `badges` branch. Since old releases are deleted, it also keeps the count of each release it has seen in `releases.json` on that branch, so a deleted release still counts. The stock shields.io counter is not used because it would also count `appcast.xml`, which installed copies fetch every day.

## If something fails

- **"No Developer ID Application identity in the certificate"**: the `.p12` holds another kind of certificate (for example "Apple Development"), or was exported without its private key. Export it again from "My Certificates".
- **Notarization is rejected**: the step prints a submission id. Run `xcrun notarytool log <id> --apple-id <email> --team-id <TEAMID>` to see which file Apple refused and why.
- **The build fails on GitHub but works locally**: the runner (`macos-26`) may have an older Swift toolchain than your Mac. The compiler error in the log names the API it does not know.
- **The app is damaged or will not open after download**: the release was built without the secrets. Check that all five are set with `gh secret list`.

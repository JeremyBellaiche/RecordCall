#!/bin/bash
# Writes build/appcast.xml, the update feed (Sparkle) for build/RecordCall.dmg.
# Usage: scripts/make-appcast.sh <base address of the downloads>
# The feed describes only this version; the DMG is signed in it with the Sparkle private key:
# the one in SPARKLE_PRIVATE_KEY if the variable is set (CI), otherwise the one in the keychain.
# Run after scripts/package-dmg.sh.
set -euo pipefail
cd "$(dirname "$0")/.."

PREFIX="${1:?Usage : scripts/make-appcast.sh <adresse de base des téléchargements>}"
DMG="build/RecordCall.dmg"
TOOL=".build/artifacts/sparkle/Sparkle/bin/generate_appcast"
[ -f "$DMG" ] || { echo "Introuvable : $DMG (lancer scripts/package-dmg.sh d'abord)" >&2; exit 1; }
[ -x "$TOOL" ] || { echo "Introuvable : $TOOL (lancer scripts/build-app.sh d'abord)" >&2; exit 1; }

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
cp "$DMG" "$STAGE/"

ARGS=(--download-url-prefix "${PREFIX%/}/" -o "$STAGE/appcast.xml" "$STAGE")
if [ -n "${SPARKLE_PRIVATE_KEY:-}" ]; then
  # Through standard input: the key appears neither in the arguments nor in a file.
  printf '%s' "$SPARKLE_PRIVATE_KEY" | "$TOOL" --ed-key-file - "${ARGS[@]}"
else
  "$TOOL" "${ARGS[@]}"
fi

grep -q 'sparkle:edSignature' "$STAGE/appcast.xml" || { echo "Flux non signé : clé privée Sparkle absente ?" >&2; exit 1; }
mv "$STAGE/appcast.xml" build/appcast.xml
echo "Flux : build/appcast.xml"

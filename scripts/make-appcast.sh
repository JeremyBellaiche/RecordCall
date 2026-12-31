#!/bin/bash
# Écrit build/appcast.xml, le flux de mises à jour (Sparkle) de build/RecordCall.dmg.
# Usage : scripts/make-appcast.sh <adresse de base des téléchargements>
# Le flux ne décrit que cette version ; le DMG y est signé avec la clé privée Sparkle :
# celle de SPARKLE_PRIVATE_KEY si la variable est définie (CI), sinon celle du trousseau.
# À lancer après scripts/package-dmg.sh.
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
  # Par l'entrée standard : la clé n'apparaît ni dans les arguments ni dans un fichier.
  printf '%s' "$SPARKLE_PRIVATE_KEY" | "$TOOL" --ed-key-file - "${ARGS[@]}"
else
  "$TOOL" "${ARGS[@]}"
fi

grep -q 'sparkle:edSignature' "$STAGE/appcast.xml" || { echo "Flux non signé : clé privée Sparkle absente ?" >&2; exit 1; }
mv "$STAGE/appcast.xml" build/appcast.xml
echo "Flux : build/appcast.xml"

#!/bin/bash
# Lance les tests. Avec les seuls Command Line Tools, le compilateur oublie
# par intermittence de charger le plugin de macros de Swift Testing : on lui
# donne son dossier explicitement quand il existe.
set -euo pipefail
cd "$(dirname "$0")/.."

PLUGINS="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [ -d "$PLUGINS" ]; then
  exec swift test -Xswiftc -plugin-path -Xswiftc "$PLUGINS" "$@"
fi
exec swift test "$@"

#!/bin/bash
# Runs the tests. With only the Command Line Tools, the compiler intermittently
# forgets to load the Swift Testing macro plugin: we give it
# its folder explicitly when it exists.
set -euo pipefail
cd "$(dirname "$0")/.."

# The tests compare French texts: we pin the language, whatever the Mac's is.
export RECORDCALL_LANG="${RECORDCALL_LANG:-fr}"

PLUGINS="$(xcode-select -p)/usr/lib/swift/host/plugins/testing"
if [ -d "$PLUGINS" ]; then
  exec swift test -Xswiftc -plugin-path -Xswiftc "$PLUGINS" "$@"
fi
exec swift test "$@"

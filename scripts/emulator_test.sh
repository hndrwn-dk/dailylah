#!/usr/bin/env bash
# Runs one on-device integration test file (emulator_flows.sh, emulator_upgrade.sh), from app/.
# Usage: emulator_test.sh <device> <test file>
# Two failures stop flutter test before any test runs. They are the tools, not the app, so they alone get
# another run, once the emulator answers on adb again (emulator_adb.sh):
# - "Failed to start Dart Development Service": one more run. DDS cannot be turned off instead: with
#   --no-dds, flutter test fails to load on-device tests ("streamListen: (-32602) Invalid params").
# - "No supported devices found …": adb lost the emulator. At most two more runs.
# Any other failure ends the run, also after such a retry.
# --no-uninstall: flutter test otherwise removes the app when it ends, and a second run would miss the saved
# data of the upgrade test and the permissions emulator_flows.sh has set.
set -euo pipefail

DEVICE="${1:?device}"
TEST="${2:?test file}"
SCRIPTS="$(cd "$(dirname "$0")" && pwd)"
# shellcheck source=scripts/emulator_adb.sh
. "$SCRIPTS/emulator_adb.sh"
LOG="$(mktemp)"
trap 'rm -f "$LOG"' EXIT

run() {
  rm -f it.json
  flutter test "$TEST" -d "$DEVICE" --no-uninstall --reporter expanded --file-reporter json:it.json 2>&1 \
    | tee "$LOG"
}
# flutter stops here before it loads a test; a report that names one means that something ran.
device_lost() {
  ! grep -q '"testStart"' it.json 2>/dev/null \
    && grep -qF "No supported devices found with name or id matching '$DEVICE'." "$LOG"
}
dds_failed() { grep -q "Failed to start Dart Development Service" it.json 2>/dev/null; }

dds=0 lost=0
until run; do
  if device_lost && [ "$lost" -lt 2 ]; then
    lost=$((lost + 1))
    echo "::warning::adb lost the emulator before $TEST ran; reconnecting and running it again ($lost of 2)."
  elif dds_failed && [ "$dds" -eq 0 ]; then
    dds=1
    echo "::warning::flutter test could not start the Dart Development Service; running $TEST once more."
  else
    if [ -s it.json ]; then
      python3 "$SCRIPTS/test_failures.py" it.json
    else
      echo "::error::flutter test stopped before $TEST ran; see the log above."
    fi
    exit 1
  fi
  reconnect_emulator "$DEVICE" || { echo "::error::$EMULATOR_STATE; $TEST did not run."; exit 1; }
done

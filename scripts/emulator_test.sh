#!/usr/bin/env bash
# Runs one on-device integration test file (emulator_flows.sh, emulator_upgrade.sh), from app/.
# Usage: emulator_test.sh <device> <test file>
# "Failed to start Dart Development Service" now and then stops flutter test before any test
# runs. That is the tool, not the app, so that one failure gets a second run. DDS cannot be
# turned off instead: with --no-dds, flutter test fails to load on-device tests
# ("streamListen: (-32602) Invalid params"). Any other failure ends the run.
set -euo pipefail

DEVICE="${1:?device}"
TEST="${2:?test file}"

run() { flutter test "$TEST" -d "$DEVICE" --reporter expanded --file-reporter json:it.json; }

run && exit 0
if grep -q "Failed to start Dart Development Service" it.json 2>/dev/null; then
  echo "::warning::flutter test could not start the Dart Development Service; running $TEST once more."
  run && exit 0
fi
python3 ../scripts/test_failures.py it.json
exit 1

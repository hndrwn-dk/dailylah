#!/usr/bin/env bash
# Shared by emulator_test.sh and emulator_maestro.sh (sourced, never run): getting the emulator back
# after adb lost it. On a busy runner adb now and then says "device offline", or drops the emulator
# from its list, while the emulator itself runs on (31 Dec 2026: flutter test and Maestro both failed
# before a test had started, and the emulator still answered on its console).

# True when Android has started and answers through adb.
emulator_answers() {
  [ "$(timeout 10 adb -s "$1" shell getprop sys.boot_completed </dev/null 2>/dev/null | tr -d '\r')" = 1 ] \
    && timeout 10 adb -s "$1" shell pm path android </dev/null >/dev/null 2>&1
}

# True while the emulator process runs: `adb emu` talks to its console and not through the lost connection.
emulator_alive() { timeout 10 adb -s "$1" emu ping </dev/null >/dev/null 2>&1; }

# reconnect_emulator DEVICE: waits until the emulator answers three times in a row (it can answer once and
# go offline again), at most about 2 minutes. Fails, with the reason in $EMULATOR_STATE, when it does not come
# back, or within seconds when the emulator itself is gone.
EMULATOR_STATE=""
reconnect_emulator() {
  local start=$SECONDS steady=0 dead=0 round
  for round in $(seq 1 60); do
    [ $((SECONDS - start)) -lt 120 ] || break
    if emulator_answers "$1"; then
      steady=$((steady + 1)) dead=0
      [ "$steady" -lt 3 ] || return 0
    else
      steady=0
      if emulator_alive "$1"; then dead=0; else dead=$((dead + 1)); fi
      if [ "$dead" -ge 3 ]; then
        # shellcheck disable=SC2034  # read by the scripts that source this file
        EMULATOR_STATE="The emulator $1 is no longer running"
        return 1
      fi
      timeout 10 adb reconnect offline </dev/null >/dev/null 2>&1 || true
      # An emulator that is not in adb's list at all is found again by a new adb server.
      if [ "$round" -eq 10 ]; then
        timeout 10 adb kill-server </dev/null >/dev/null 2>&1 || true
        timeout 20 adb start-server </dev/null >/dev/null 2>&1 || true
      fi
    fi
    sleep 2
  done
  # shellcheck disable=SC2034
  EMULATOR_STATE="The emulator $1 runs but did not answer on adb within 2 minutes"
  return 1
}

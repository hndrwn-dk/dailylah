#!/usr/bin/env bash
# Maestro flows (app/maestro) on the release build, as a person would use it (docs/QA.md).
# - Release run (app workflow, AAB_ARTIFACT set): a universal APK made with bundletool from the
#   exact App Bundle that goes to Google Play, signed with a throwaway key (the upload key never
#   reaches this job; the signature does not change how the app behaves).
# - Pull request: the R8 release APK built from this commit (debug key, no CI secrets).
# Fails when the installed build is debuggable, i.e. not a release build.
# Before the flows: waits until the emulator answers on adb and wakes the API on Render. A failed
# run prints why (report.xml, the failed step, crash buffer, app log, screen) and runs every flow
# once more; passing then is a warning ("Maestro flaky"), failing twice fails the job. Only an attempt
# that ended because adb lost the emulator ("device offline") is run again beyond that, at most twice
# more than the two; a flow that fails for any other reason in a second or later attempt ends the job.
set -euo pipefail
trap 'echo "::error file=$0,line=$LINENO::Failed: $BASH_COMMAND"' ERR

PKG=com.tursinalabs.dailylah
DEVICE=emulator-5554
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${RUNNER_TEMP:-/tmp}/maestro-out"
mkdir -p "$OUT"
# shellcheck source=scripts/emulator_adb.sh
. "$ROOT/scripts/emulator_adb.sh"
SUMMARY="${GITHUB_STEP_SUMMARY:-/dev/null}"

if [ -n "${AAB_ARTIFACT:-}" ]; then
  AAB="${RUNNER_TEMP:-/tmp}/aab/dailylah.aab"
  KS="${RUNNER_TEMP:-/tmp}/maestro.jks"
  keytool -genkeypair -keystore "$KS" -storepass maestro -keypass maestro -alias maestro \
    -keyalg RSA -keysize 2048 -validity 1 -dname "CN=Maestro CI" >/dev/null 2>&1
  java -jar "${RUNNER_TEMP:-/tmp}/bundletool.jar" build-apks --mode=universal --overwrite \
    --bundle="$AAB" --output="$OUT/dailylah.apks" \
    --ks="$KS" --ks-pass=pass:maestro --ks-key-alias=maestro --key-pass=pass:maestro
  unzip -o -q "$OUT/dailylah.apks" universal.apk -d "$OUT"
  APK="$OUT/universal.apk"
  SOURCE="universal APK from the App Bundle uploaded to Google Play"
else
  APK="$ROOT/app/build/app/outputs/flutter-apk/app-release.apk"
  SOURCE="R8 release APK built from this commit"
fi

AAPT=$(ls "$ANDROID_HOME"/build-tools/*/aapt | tail -1)
if "$AAPT" dump badging "$APK" | grep -q "application-debuggable"; then
  echo "::error::$APK is debuggable; Maestro must test a release build."
  exit 1
fi
VERSION=$("$AAPT" dump badging "$APK" | sed -n "s/.*versionName='\([^']*\)'.*/\1/p")
{
  echo "### Maestro flows (release build)"
  echo "- Tested: $SOURCE, version $VERSION"
} >> "$SUMMARY"

API="https://dailylah-api.onrender.com"
ADB=(adb -s "$DEVICE")

# Workflow commands take one line; keep server and log text from breaking them.
clean() { tr -d '\r%' | tr '\n' ' ' | sed 's/::/: :/g' | cut -c1-400; }

# The emulator runner reports "booted" before adb always answers ("device offline" in some runs).
wait_for_device() {
  reconnect_emulator "$DEVICE" || echo "::warning::$EMULATOR_STATE; running the flows anyway."
}

# lost_connection DIR...: true when Maestro's debug output there has a failed step and every failed step
# failed because adb had lost the emulator, in adb's own words. report.xml only says "Unknown error".
lost_connection() {
  python3 - "$DEVICE" "$@" <<'EOF'
import glob, json, os, re, sys
device = re.escape(sys.argv[1])
lost = re.compile(rf"Command failed \(host:transport:{device}\): (device offline|device '{device}' not found)")
errors = []
def walk(node):
    if isinstance(node, list):
        for c in node:
            walk(c)
    elif isinstance(node, dict):
        meta = node.get("metadata")
        if isinstance(meta, dict) and meta.get("status") == "FAILED":
            error = meta.get("error")
            errors.append(str(error.get("message") if isinstance(error, dict) else error).strip())
        for c in node.values():
            walk(c)
for d in sys.argv[2:]:
    for f in glob.glob(os.path.join(glob.escape(d), "**", "commands*.json"), recursive=True):
        try:
            walk(json.load(open(f, encoding="utf-8")))
        except (OSError, ValueError):
            sys.exit(1)
sys.exit(0 if errors and all(lost.fullmatch(e) for e in errors) else 1)
EOF
}

# attempt_lost N: attempt N ended only because adb lost the emulator. The flows at the largest font size
# have tries of their own: one that failed for another reason makes it a real failure.
attempt_lost() {
  [ ! -e "$OUT/attempt-$1/large-text-failed" ] && lost_connection "$OUT/attempt-$1"
}

# The sample alerts flow opens the notification shade. When an attempt stops there (30 Dec 2026: Maestro
# lost the emulator), the shade stays over the app and a new install does not close it.
close_shade() {
  timeout 10 "${ADB[@]}" shell cmd statusbar collapse >/dev/null 2>&1 \
    || echo "::warning::Could not close the notification shade; it may cover the app."
}

# Render's free tier sleeps; wake the API here so a cold start does not land inside a flow.
warm_api() {
  local start=$SECONDS
  while [ $((SECONDS - start)) -lt 90 ]; do
    if curl -fsS -m 20 -o /dev/null "$API/health" 2>/dev/null; then
      echo "API awake after $((SECONDS - start)) s"
      return 0
    fi
    sleep 5
  done
  echo "::warning::$API/health did not answer within 90 s; the flows may wait for a cold start."
}

# One video of the whole attempt, made here and not by the flows: Maestro's stopRecording fails the
# flow when it cannot fetch the file. Nothing in these two functions can fail or hold up a run.
VIDEO=/sdcard/dailylah-maestro.mp4
RECORDER=""
start_video() {
  timeout 10 "${ADB[@]}" shell rm -f "$VIDEO" >/dev/null 2>&1 || true
  # No time limit needs Android 14 or later (the emulator here runs 15).
  "${ADB[@]}" shell screenrecord --time-limit 0 --bit-rate 100000 "$VIDEO" </dev/null >/dev/null 2>&1 &
  RECORDER=$!
}

# stop_video DIR: ends the recording, waits for the file to be finished and fetches it into DIR.
stop_video() {
  [ -n "$RECORDER" ] || return 0
  timeout 10 "${ADB[@]}" shell pkill -INT screenrecord >/dev/null 2>&1 || true
  for _ in $(seq 1 15); do
    kill -0 "$RECORDER" 2>/dev/null || break
    sleep 1
  done
  kill "$RECORDER" 2>/dev/null || true
  wait "$RECORDER" 2>/dev/null || true
  RECORDER=""
  timeout 60 "${ADB[@]}" pull "$VIDEO" "$1/video.mp4" >/dev/null 2>&1 \
    || echo "::warning title=Maestro video::No video of this attempt; the flows are not affected."
  return 0
}

# attempt N: run_attempt with its video; the result is that of the flows alone.
attempt() {
  local result=0
  run_attempt "$1" || result=$?
  stop_video "$OUT/attempt-$1"
  return "$result"
}

# run_attempt N: fresh install, then every flow in order. Results go to $OUT/attempt-N.
run_attempt() {
  local dir="$OUT/attempt-$1"
  mkdir -p "$dir"
  wait_for_device
  # Singapore time, as users have it: the emulator image runs on UTC, which shows night-time cards
  # (no trains, buses stopped) in the Singapore afternoon.
  "${ADB[@]}" shell cmd alarm set-timezone Asia/Singapore >/dev/null 2>&1 \
    || echo "::warning::Could not set the emulator to Singapore time; flows run on its default zone."
  start_video
  "${ADB[@]}" uninstall "$PKG" >/dev/null 2>&1 || true
  "${ADB[@]}" install "$APK" >/dev/null
  close_shade
  "${ADB[@]}" logcat -c 2>/dev/null || true
  # Screenshots go to --test-output-dir (Maestro 2 ignores the working directory).
  "${ADB[@]}" shell settings put system font_scale 1.0 >/dev/null 2>&1 || true
  (cd "$dir" && maestro --device "$DEVICE" test --config "$ROOT/app/maestro/config.yaml" \
    "$ROOT/app/maestro" --format junit --output "$dir/report.xml" --debug-output "$dir/debug" \
    --test-output-dir "$dir/output") || return $?
  # The same install and household at the largest font size (app/maestro/large_text).
  # Maestro's first session has just removed its driver, and its second one installs it again:
  # adb can answer "device offline" for a moment, which fails the flow in its first second. These
  # flows need nothing but the saved household, so they alone are tried up to three times.
  local big=0 try why
  for try in 1 2 3; do
    big=0
    wait_for_device
    for _ in $(seq 1 30); do
      "${ADB[@]}" shell true >/dev/null 2>&1 && break
      sleep 2
    done
    "${ADB[@]}" shell settings put system font_scale 2.0 \
      || { echo "::error::Could not set the font size on the emulator."; return 1; }
    sleep 5
    rm -rf "$dir/report-large-text.xml" "$dir/debug-large-text" "$dir/output-large-text"
    (cd "$dir" && maestro --device "$DEVICE" test --config "$ROOT/app/maestro/large_text/config.yaml" \
      "$ROOT/app/maestro/large_text" --format junit --output "$dir/report-large-text.xml" \
      --debug-output "$dir/debug-large-text" --test-output-dir "$dir/output-large-text") || big=$?
    [ "$big" -eq 0 ] && break
    lost_connection "$dir/debug-large-text" "$dir/output-large-text" || touch "$dir/large-text-failed"
    # Say why, so a flow that really fails now and then is not taken for an adb hiccup: the
    # report of this try is replaced by the next one.
    why=$(python3 - "$dir/report-large-text.xml" <<'PY' 2>/dev/null | clean
import sys
import xml.etree.ElementTree as ET
try:
    for case in ET.parse(sys.argv[1]).getroot().iter("testcase"):
        bad = case.find("failure") if case.find("failure") is not None else case.find("error")
        if bad is not None:
            msg = (bad.get("message") or bad.text or "").strip().splitlines()
            print(f"{case.get('name')}: {msg[0] if msg else 'no message'}")
except (OSError, ET.ParseError):
    print("no report (Maestro did not start the flow)")
PY
    )
    echo "::warning title=Maestro large text::Try $try of 3 failed: ${why:-unknown}"
    echo "- ⚠️ Large text, try $try of 3 failed: ${why:-unknown}" >> "$SUMMARY"
    sleep 10
  done
  "${ADB[@]}" shell settings put system font_scale 1.0 >/dev/null 2>&1 || true
  return "$big"
}

# flow_lines N: one line per flow in the job summary, from the JUnit report.
flow_lines() {
  python3 - "$OUT/attempt-$1" <<'EOF'
import os, sys
import xml.etree.ElementTree as ET
try:
    root = ET.parse(os.path.join(sys.argv[1], "report.xml")).getroot()
except (OSError, ET.ParseError):
    print("- No report: Maestro did not finish.")
    raise SystemExit
cases = list(root.iter("testcase"))
# The flows at the largest font size run only after all of these passed.
try:
    cases += ET.parse(os.path.join(sys.argv[1], "report-large-text.xml")).getroot().iter("testcase")
except (OSError, ET.ParseError):
    pass
for case in cases:
    failed = case.find("failure") is not None or case.find("error") is not None
    print(f"- {case.get('name')}: {'❌ failed' if failed else '✅ passed'}")
EOF
}

# reasons N: "flow: message" for each failed flow (report.xml, else the failed step in debug/).
reasons() {
  python3 - "$OUT/attempt-$1" <<'EOF'
import glob, json, os, sys
import xml.etree.ElementTree as ET
d = sys.argv[1]
out = []
try:
    cases = list(ET.parse(os.path.join(d, "report.xml")).getroot().iter("testcase"))
    try:
        cases += ET.parse(os.path.join(d, "report-large-text.xml")).getroot().iter("testcase")
    except (OSError, ET.ParseError):
        pass
    for case in cases:
        bad = case.find("failure") if case.find("failure") is not None else case.find("error")
        if bad is not None:
            msg = (bad.get("message") or bad.text or "").strip().splitlines()
            out.append(f"{case.get('name')}: {msg[0] if msg else 'no message'}")
except (OSError, ET.ParseError):
    out.append("Maestro did not finish (no report.xml)")
print("; ".join(out) or "unknown")
EOF
}

# diagnose N: why attempt N failed, in the job log (artifacts cannot always be read).
diagnose() {
  local dir="$OUT/attempt-$1"
  echo "::group::Attempt $1: failed flows (report.xml)"
  python3 - "$dir" <<'EOF' || true
import os, sys
import xml.etree.ElementTree as ET
try:
    cases = list(ET.parse(os.path.join(sys.argv[1], "report.xml")).getroot().iter("testcase"))
except (OSError, ET.ParseError):
    print("No report.xml: Maestro stopped before writing it.")
    raise SystemExit
try:
    cases += ET.parse(os.path.join(sys.argv[1], "report-large-text.xml")).getroot().iter("testcase")
except (OSError, ET.ParseError):
    pass
for case in cases:
    for tag in ("failure", "error"):
        bad = case.find(tag)
        if bad is not None:
            print(f"{case.get('name')} ({case.get('time')} s): {bad.get('message') or ''}")
            if bad.text and bad.text.strip():
                print("  " + "\n  ".join(bad.text.strip().splitlines()[:20]))
EOF
  echo "::endgroup::"
  echo "::group::Attempt $1: last steps before the failure (debug output)"
  python3 - "$dir" <<'EOF' || true
import glob, json, os, sys
d = sys.argv[1]
def describe(cmd):
    if not isinstance(cmd, dict) or not cmd:
        return str(cmd)[:200]
    name, body = next(iter(cmd.items()))
    return f"{name} {json.dumps(body, separators=(',', ':'))[:200]}"
def command_lists(node):
    # commands*.json is a list of {command, metadata}; find such lists wherever they sit.
    if isinstance(node, list):
        if node and all(isinstance(c, dict) and "metadata" in c for c in node):
            yield node
        for c in node:
            yield from command_lists(c)
    elif isinstance(node, dict):
        for v in node.values():
            yield from command_lists(v)
found = False
files = glob.glob(os.path.join(d, "**", "commands*.json"), recursive=True)
for f in sorted(files):
    try:
        data = json.load(open(f))
    except (OSError, ValueError):
        continue
    for cmds in command_lists(data):
        failed = [i for i, c in enumerate(cmds) if (c.get("metadata") or {}).get("status") == "FAILED"]
        if not failed:
            continue
        found = True
        i = failed[0]
        print(f"{os.path.relpath(f, d)}:")
        for c in cmds[max(0, i - 5):i + 1]:
            print(f"  {(c.get('metadata') or {}).get('status', '?'):9} {describe(c.get('command'))}")
        err = (cmds[i].get("metadata") or {}).get("error") or {}
        print(f"  error: {err.get('message') if isinstance(err, dict) else err}")
if not found:
    logs = sorted(glob.glob(os.path.join(d, "**", "maestro.log"), recursive=True))
    names = sorted(os.path.relpath(p, d) for p in glob.glob(os.path.join(d, "**", "*"), recursive=True))
    print(f"No failed step in {len(files)} commands*.json file(s). Files: {', '.join(names[:30]) or 'none'}")
    if logs:
        lines = open(logs[-1], errors="replace").read().splitlines()
        print(f"Last lines of {os.path.relpath(logs[-1], d)}:")
        print("\n".join(lines[-40:]))
EOF
  echo "::endgroup::"
  echo "::group::Attempt $1: crash buffer (adb logcat -b crash)"
  "${ADB[@]}" logcat -d -b crash 2>/dev/null | tail -100 || true
  echo "::endgroup::"
  echo "::group::Attempt $1: app log (flutter, AndroidRuntime, $PKG)"
  "${ADB[@]}" logcat -d -v time 2>/dev/null | grep -E "flutter|AndroidRuntime|$PKG" \
    | grep -vE "I/Maestro|D/UiDevice|WindowManager|AppsFilter|nativeloader|ImeTracker" \
    | cut -c1-300 | tail -200 || true
  echo "::endgroup::"
  echo "::group::Attempt $1: screen when the flows stopped"
  maestro --device "$DEVICE" hierarchy 2>/dev/null | python3 -c '
import json, sys
def walk(n):
    a = n.get("attributes", {})
    for k in ("text", "accessibilityText", "hintText", "resource-id"):
        v = (a.get(k) or "").strip()
        if v:
            print(f"{k}: {v[:160]}")
    for c in n.get("children", []):
        walk(c)
try:
    walk(json.load(sys.stdin))
except ValueError:
    print("(no hierarchy)")
' || true
  echo "::endgroup::"
  "${ADB[@]}" logcat -d -t 400 '*:E' > "$dir/logcat-errors.txt" 2>/dev/null || true
}

warm_api

# An attempt that adb cut off says nothing about the app, so it may be repeated twice more than the two
# attempts every run has. Not after half an hour: the job stops at 60 minutes (emulator.yml).
MAX_LOST=2
LATEST_EXTRA=1800
n=0 lost=0 flaky="" history=""
while :; do
  n=$((n + 1))
  # "|| rc=$?" keeps the ERR trap quiet: a failed first attempt is not yet a job failure.
  rc=0
  attempt "$n" || rc=$?
  echo "- Attempt $n:" >> "$SUMMARY"
  flow_lines "$n" | sed 's/^/  /' >> "$SUMMARY"
  [ "$rc" -ne 0 ] || break

  why=$(reasons "$n" | clean)
  diagnose "$n"
  if attempt_lost "$n"; then
    why="adb lost the emulator (device offline) in $why"
    history="$history Attempt $n: $why."
    lost=$((lost + 1))
    if [ "$lost" -gt "$MAX_LOST" ] || { [ "$n" -ge 2 ] && [ "$SECONDS" -ge "$LATEST_EXTRA" ]; }; then break; fi
  else
    history="$history Attempt $n: $why."
    [ "$n" -lt 2 ] || break
    flaky="$why"
  fi
  if ! reconnect_emulator "$DEVICE"; then
    history="$history $EMULATOR_STATE."
    break
  fi
  # One more run of every flow (01 sets up the household the others need), on a fresh install.
  echo "Attempt $n failed ($why); running all flows once more."
  warm_api
done

if [ "$rc" -ne 0 ]; then
  echo "::error title=Maestro::Failed after $n attempt(s).$history"
elif [ -n "$flaky" ]; then
  echo "::warning title=Maestro flaky::Passed on retry.$history"
  echo "- ⚠️ Maestro flaky: passed on retry.$history" >> "$SUMMARY"
elif [ "$lost" -gt 0 ]; then
  echo "::warning title=Maestro lost the emulator::Passed on retry.$history"
  echo "- ⚠️ adb lost the emulator: passed on retry.$history" >> "$SUMMARY"
fi
if [ "$n" -gt 1 ] || [ "$rc" -ne 0 ]; then
  echo "- Screenshots, videos, reports and logs: artifact maestro-results" >> "$SUMMARY"
else
  # Nothing to keep when every flow passed the first time.
  rm -rf "$OUT/attempt-1"
fi
exit "$rc"

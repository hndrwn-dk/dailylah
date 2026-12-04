#!/usr/bin/env bash
# Runs in each emulator job before the emulator starts (.github/workflows/emulator.yml).
# Downloads are what broke these jobs, not the app: a corrupt SDK zip ("Error reading Zip
# content" for the emulator, the system image or the NDK) and Maven Central refusing Gradle
# with 429 Too Many Requests. Here they are done once, with retries, so the emulator step
# finds everything on disk and its builds work offline from the local Gradle cache.
# Usage: emulator_prepare.sh <api-level> [debug|release]
#   <api-level>      the system image the emulator step will start (google_apis, x86_64)
#   debug|release    also build that APK of this commit (resolves every Gradle dependency;
#                    the builds in the emulator step then only reuse it)
set -euo pipefail
trap 'echo "::error file=$0,line=$LINENO::Failed: $BASH_COMMAND"' ERR

API="${1:?api level}"
MODE="${2:-}"
case "$MODE" in ""|debug|release) ;; *) echo "::error::Unknown build mode: $MODE"; exit 1 ;; esac
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SDKMANAGER="$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager"

# Three tries, 20 s then 40 s apart: a corrupt download or a 429 rarely repeats.
retry() {
  local n
  for n in 1 2 3; do
    "$@" && return 0
    [ "$n" = 3 ] && break
    echo "::warning::Attempt $n of 3 failed, retrying: $*"
    sleep $((n * 20))
  done
  return 1
}

PACKAGES=(emulator "system-images;android-$API;google_apis;x86_64")
# The NDK the Flutter SDK asks for (flutter.ndkVersion); Gradle would download it mid-build.
if [ -n "${FLUTTER_ROOT:-}" ]; then
  NDK=$(sed -n 's/.*val ndkVersion: String = "\([0-9.]*\)".*/\1/p' \
    "$FLUTTER_ROOT/packages/flutter_tools/gradle/src/main/kotlin/FlutterExtension.kt" 2>/dev/null || true)
  if [ -n "$NDK" ]; then
    PACKAGES+=("ndk;$NDK")
  else
    echo "::warning::Could not read flutter.ndkVersion; Gradle downloads the NDK itself."
  fi
fi
# Already installed packages are skipped. sdkmanager can warn about a corrupt zip and still
# exit 0, so success is what --list_installed shows afterwards. Progress bars are dropped.
install_sdk() {
  "$SDKMANAGER" --install "${PACKAGES[@]}" | tr '\r' '\n' | grep -v '^\[' || true
  local installed p
  installed=$("$SDKMANAGER" --list_installed | awk '{print $1}')
  for p in "${PACKAGES[@]}"; do
    grep -qxF "$p" <<<"$installed" || { echo "Not installed: $p"; return 1; }
  done
}
# Still missing after three tries: carry on. The emulator step and Gradle download what is
# missing once more, and fail with their own error if that fails too.
retry install_sdk || echo "::warning::SDK packages still missing after 3 tries; the next steps download them again."

if [ -n "$MODE" ]; then
  cd "$ROOT/app"
  retry flutter build apk "--$MODE" || { echo "::error::flutter build apk --$MODE failed 3 times."; exit 1; }
fi

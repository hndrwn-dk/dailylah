"""scripts/emulator_test.sh and scripts/emulator_maestro.sh with fake adb, flutter and maestro on
PATH: only a lost connection to the emulator gets extra tries, a real failure none."""

import json
import os
import shutil
import subprocess
from pathlib import Path

import pytest

SCRIPTS = Path(__file__).resolve().parents[2] / "scripts"
TEST = "integration_test/app_test.dart"

pytestmark = pytest.mark.skipif(
    any(shutil.which(x) is None for x in ("bash", "timeout", "python3")), reason="needs bash"
)

# "offline N": adb loses the emulator after the next failure and has it back after N questions.
# "away": it never comes back, but its console answers. "dead": the emulator is gone.
ADB = """#!/usr/bin/env bash
echo "$*" >> "$FAKE/adb.log"
state=$(cat "$FAKE/state")
case "$*" in
  "reconnect offline"|kill-server|start-server) exit 0 ;;
  *" emu ping") [ "$state" != dead ]; exit ;;
esac
if [ "$state" = dead ] || [ "$state" = away ]; then echo "adb: device offline" >&2; exit 1; fi
if [ "$state" -gt 0 ]; then
  echo $((state - 1)) > "$FAKE/state"
  echo "adb: device offline" >&2
  exit 1
fi
case "$*" in *"getprop sys.boot_completed") echo 1 ;; esac
"""
NEXT = """#!/usr/bin/env bash
next() {
  outcome=$(head -n 1 "$FAKE/plan"); sed -i 1d "$FAKE/plan"
  [ -n "$outcome" ] || { echo "UNPLANNED RUN"; echo x >> "$FAKE/unplanned"; exit 1; }
  echo "$outcome" >> "$FAKE/runs"
  case "$outcome" in lost|dds) cp "$FAKE/after" "$FAKE/state" ;; esac
}
"""
# What flutter 3.47.9 printed and reported in the runs of 31 Dec 2026.
FLUTTER = (
    NEXT
    + """next
[[ "$*" == *" --no-uninstall "* ]] || { echo "would remove the app"; exit 1; }
start='{"test":{"id":1,"name":"%s"},"type":"testStart"}\\n'
done='{"testID":1,"result":"%s","hidden":false,"type":"testDone"}\\n'
case "$outcome" in
  pass) printf "$start$done" "a flow" success > it.json; exit 0 ;;
  lost) echo "No supported devices found with name or id matching 'emulator-5554'." ;;
  dds)
    printf "$start" "loading x" > it.json
    echo '{"testID":1,"error":"Failed to load \\\\"x\\\\": Failed to start Dart Development Service","type":"error"}' >> it.json
    printf "$done" error >> it.json ;;
  fail) printf "$start$done" "a flow" failure > it.json ;;
  # A test that fails while it prints the words of a lost connection is a failure.
  liar)
    printf "$start$done" "a flow" failure > it.json
    echo "No supported devices found with name or id matching 'emulator-5554'." ;;
  crash) echo "Gradle task assembleDebug failed" ;;
esac
exit 1
"""  # noqa: E501 - one line of flutter's report
)
MAESTRO = """#!/usr/bin/env python3
import json, os, sys
from pathlib import Path
fake, args = Path(os.environ["FAKE"]), sys.argv[1:]
if "test" not in args:
    sys.exit(0)
plan = (fake / "plan").read_text().split()
if not plan:
    (fake / "unplanned").write_text("x")
    sys.exit(1)
outcome = plan.pop(0)
(fake / "plan").write_text("\\n".join(plan))
with (fake / "runs").open("a") as f:
    f.write(outcome + "\\n")
OFFLINE = "Command failed (host:transport:emulator-5554): device offline"
ERRORS = {
    "pass": [], "lost": [OFFLINE], "fail": ['Assertion is false: "x" is visible'],
    "gone": ["Command failed (host:transport:emulator-5554): device 'emulator-5554' not found"],
    "both": [OFFLINE, "No visible element found: x"],
    "liar": ['Assertion is false: "device offline" is visible'], "died": [],
}
def after(flag):
    return Path(args[args.index(flag) + 1])
steps = [{"command": {"launchAppCommand": {}}, "metadata": {"status": "COMPLETED"}}] + [
    {"command": {"x": {}}, "metadata": {"status": "FAILED", "error": {"message": e}}}
    for e in ERRORS[outcome]
]
out = after("--test-output-dir") / "2026-12-31_110841" / "01 Onboarding"
out.mkdir(parents=True)
(out / "commands.json").write_text(json.dumps(steps))
failure = "" if outcome == "pass" else "<failure>Unknown error</failure>"
after("--output").write_text(
    '<testsuites><testsuite><testcase name="01 Onboarding" time="2">'
    f"{failure}</testcase></testsuite></testsuites>"
)
if outcome in ("lost", "gone"):
    (fake / "state").write_text((fake / "after").read_text())
sys.exit(outcome != "pass")
"""


class Emulator:
    def __init__(self, tmp: Path):
        self.dir, self.bin = tmp / "fake", tmp / "bin"
        self.dir.mkdir()
        self.bin.mkdir()
        self.work = tmp / "app"
        self.work.mkdir()
        fakes = {"adb": ADB, "flutter": FLUTTER, "maestro": MAESTRO}
        fakes |= dict.fromkeys(("sleep", "curl"), "#!/bin/sh\n")
        for name, text in fakes.items():
            self._put(self.bin / name, text)
        aapt = tmp / "sdk/build-tools/36.0.0/aapt"
        aapt.parent.mkdir(parents=True)
        self._put(aapt, "#!/bin/sh\necho \"package: versionName='1.0'\"\n")
        self.env = {k: v for k, v in os.environ.items() if k != "AAB_ARTIFACT"} | {
            "PATH": f"{self.bin}{os.pathsep}{os.environ['PATH']}",
            "FAKE": str(self.dir),
            "RUNNER_TEMP": str(tmp),
            "ANDROID_HOME": str(tmp / "sdk"),
            "GITHUB_STEP_SUMMARY": str(tmp / "summary.md"),
        }

    @staticmethod
    def _put(path: Path, text: str) -> None:
        path.write_text(text)
        path.chmod(0o755)

    def run(self, script: str, plan: str, after: str = "4") -> tuple[int, str, str]:
        """[plan]: what each run ends in. [after]: the state of adb once the emulator is lost."""
        for name, text in {"plan": plan.replace(" ", "\n") + "\n", "after": after}.items():
            (self.dir / name).write_text(text)
        (self.dir / "state").write_text("0")
        args = ["emulator-5554", TEST] if script == "emulator_test.sh" else []
        done = subprocess.run(  # noqa: S603 - this repo's script against fake tools
            ["bash", str(SCRIPTS / script), *args],  # noqa: S607 - bash from PATH
            cwd=self.work,
            env=self.env,
            capture_output=True,
            text=True,
            timeout=120,
        )
        assert not (self.dir / "unplanned").exists(), "more runs than planned"
        runs = " ".join((self.dir / "runs").read_text().split())
        return done.returncode, runs, done.stdout + done.stderr

    @property
    def adb_calls(self) -> str:
        return (self.dir / "adb.log").read_text() if (self.dir / "adb.log").exists() else ""


@pytest.fixture
def emulator(tmp_path: Path) -> Emulator:
    return Emulator(tmp_path)


@pytest.mark.parametrize(
    ("plan", "ran", "code"),
    [
        ("pass", "pass", 0),
        ("lost pass", "lost pass", 0),
        ("dds pass", "dds pass", 0),
        # 31 Dec 2026, twice: DDS did not start, and the second run found no emulator.
        ("dds lost pass", "dds lost pass", 0),
        ("lost lost lost pass", "lost lost lost", 1),
        ("dds dds pass", "dds dds", 1),
        ("dds lost lost dds pass", "dds lost lost dds", 1),
        # A real failure is final, at once and after a retry.
        ("fail pass", "fail", 1),
        ("lost fail pass", "lost fail", 1),
        ("dds fail pass", "dds fail", 1),
        ("liar pass", "liar", 1),
        ("crash pass", "crash", 1),
        ("lost crash pass", "lost crash", 1),
    ],
)
def test_flutter_runs(emulator, plan, ran, code):
    got, runs, log = emulator.run("emulator_test.sh", plan)
    assert (got, runs) == (code, ran), log
    assert ("::error" in log) == (code != 0), log


def test_flutter_waits_until_the_emulator_answers_again(emulator):
    code, _, log = emulator.run("emulator_test.sh", "lost pass", after="25")
    assert code == 0, log
    assert (emulator.dir / "state").read_text().strip() == "0"
    assert "reconnect offline" in emulator.adb_calls and "start-server" in emulator.adb_calls


@pytest.mark.parametrize("script", ["emulator_test.sh", "emulator_maestro.sh"])
@pytest.mark.parametrize(
    ("after", "reason", "most"),
    [("away", "did not answer on adb within 2 minutes", 60), ("dead", "is no longer running", 3)],
)
def test_an_emulator_that_does_not_come_back_fails_clearly(emulator, script, after, reason, most):
    code, runs, log = emulator.run(script, "lost pass", after=after)
    assert (code, runs) == (1, "lost"), log
    assert reason in log.split("::error")[-1]
    assert emulator.adb_calls.count("emu ping") == most


@pytest.mark.parametrize(
    ("plan", "ran", "code"),
    [
        # A passed attempt is two runs of Maestro: the flows, then those at the largest font size.
        ("pass pass", "pass pass", 0),
        ("lost pass pass", "lost pass pass", 0),
        ("gone pass pass", "gone pass pass", 0),
        # 31 Dec 2026: "device offline" in both attempts.
        ("lost lost pass pass", "lost lost pass pass", 0),
        ("lost lost lost pass pass", "lost lost lost", 1),
        # Two attempts for everything else, as always.
        ("fail pass pass", "fail pass pass", 0),
        ("fail fail pass pass", "fail fail", 1),
        ("lost fail pass pass", "lost fail", 1),
        ("lost lost fail pass pass", "lost lost fail", 1),
        ("fail lost fail pass pass", "fail lost fail", 1),
        ("both both pass pass", "both both", 1),
        ("liar liar pass pass", "liar liar", 1),
        ("died died pass pass", "died died", 1),
        # Largest font size: three tries in an attempt; lost only when adb cut off all of them.
        ("pass lost pass", "pass lost pass", 0),
        (
            "pass fail fail lost pass fail fail lost pass",
            "pass fail fail lost pass fail fail lost",
            1,
        ),
        ("pass lost lost lost pass lost lost lost pass pass",) * 2 + (0,),
    ],
)
def test_maestro_attempts(emulator, plan, ran, code):
    got, runs, log = emulator.run("emulator_maestro.sh", plan)
    assert (got, runs) == (code, ran), log
    assert ("::error title=Maestro::" in log) == (code != 0), log
    if code == 0 and "fail" in plan:
        assert "::warning title=Maestro flaky::" in log
    elif code == 0 and plan.startswith(("lost", "gone")):
        assert "::warning title=Maestro lost the emulator::" in log


def test_the_fake_commands_file_is_maestros_shape(emulator):
    """As in the log of 31 Dec 2026: the reason is only in commands.json, report.xml has none."""
    _, _, log = emulator.run("emulator_maestro.sh", "fail fail")
    step = next(emulator.dir.parent.glob("maestro-out/attempt-1/output/**/commands.json"))
    assert json.loads(step.read_text())[-1]["metadata"]["status"] == "FAILED"
    assert 'error: Assertion is false: "x" is visible' in log

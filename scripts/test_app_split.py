#!/usr/bin/env python3
"""The app's tests on several simulators at once. Started by scripts/test_app.sh when SIMULATORS says how many.

test_app_split.py SIMULATOR COUNT [-only-testing:UnfoldTests/SUITE...]

Builds once and splits the suites by how long they took the last time. The simulators are SIMULATOR (a name or
UDID) and "<its name> 2" and so on: made like it if they are not there, and shut down at the end if they were not
running. The last one gets no list of its suites but of what the others have, so a suite that is not known here
runs too. Stdlib only.
"""

import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from pick_tests import ROOT, test_files

TIMES = Path.home() / ".local/share/unfold/suite-times.json"
BUILT = ROOT / "build/app-tests"
PREFIX = "-only-testing:UnfoldTests/"
# Xcode writes its whole environment into its build folder: no 1Password token for it.
os.environ.pop("OP_SERVICE_ACCOUNT_TOKEN", None)


def simctl(*words):
    return subprocess.run(
        ["xcrun", "simctl", *words], check=True, capture_output=True, text=True
    ).stdout.strip()


def simulators(first, count):
    """The UDIDs, and those of them that were not running."""
    runtimes = json.loads(simctl("list", "devices", "available", "-j"))["devices"]
    all_of_them = [
        (runtime, device) for runtime, devices in runtimes.items() for device in devices
    ]
    found = [(r, d) for r, d in all_of_them if first in (d["name"], d["udid"])]
    if not found:
        sys.exit(f"test_app_split: no simulator {first}")
    runtime, model = found[-1]
    chosen = [model]
    for number in range(2, count + 1):
        name = f"{model['name']} {number}"
        same = [d for r, d in all_of_them if d["name"] == name and r == runtime]
        chosen.append(
            same[0]
            if same
            else {
                "udid": simctl("create", name, model["deviceTypeIdentifier"], runtime),
                "state": "Shutdown",
            }
        )
    return [d["udid"] for d in chosen], [
        d["udid"] for d in chosen if d["state"] != "Booted"
    ]


def split(suites, count, times):
    """Longest first, each to the simulator that has the least to do."""
    groups = [[] for _ in range(min(count, len(suites)))]
    lengths = [0.0] * len(groups)
    for suite in sorted(suites, key=lambda s: -times.get(s, 10)):
        least = lengths.index(min(lengths))
        groups[least].append(suite)
        lengths[least] += times.get(suite, 10) + 0.1
    return groups


def seconds(test):
    """Of a test with arguments, all of its cases: Xcode gives their average."""
    cases = [c.get("durationInSeconds", 0) for c in test.get("children", [])]
    return max(test.get("durationInSeconds", 0), sum(cases))


def suites_in(result):
    """Each suite that ran, with the seconds of its tests. Not from the log: the app's lines cut into others there."""
    answer = subprocess.run(
        ["xcrun", "xcresulttool", "get", "test-results", "tests", "--path", result],
        check=True,
        capture_output=True,
        text=True,
    )
    plans = json.loads(answer.stdout)["testNodes"]
    return {
        suite["name"]: [seconds(test) for test in suite.get("children", [])]
        for plan in plans
        for bundle in plan.get("children", [])
        for suite in bundle.get("children", [])
    }


def main(first, count, wanted):
    known = [suite for suites in test_files("app").values() for suite in suites]
    if any(not word.startswith(PREFIX) for word in wanted):
        sys.exit(
            f"test_app_split: only {PREFIX}SUITE can be asked of several simulators"
        )
    suites = [word.removeprefix(PREFIX) for word in wanted] or known
    times = json.loads(TIMES.read_text()) if TIMES.exists() else {}
    groups = split(suites, count, times)
    logs, runs, started = Path(tempfile.mkdtemp()), [], []
    try:
        udids, started = simulators(first, len(groups))
        products = BUILT / "Build/Products"
        for old in products.glob("*.xctestrun"):
            old.unlink()
        subprocess.run(
            [
                "xcodebuild",
                "build-for-testing",
                "-project",
                "Unfold.xcodeproj",
                "-scheme",
                "Unfold",
                "-derivedDataPath",
                str(BUILT),
                "-destination",
                f"platform=iOS Simulator,arch=arm64,id={udids[0]}",
                "CODE_SIGN_IDENTITY=-",
                "CODE_SIGNING_REQUIRED=NO",
                # Nobody reads the index, and scan_secrets.sh takes a line of it for a key.
                "COMPILER_INDEX_STORE_ENABLE=NO",
                "-quiet",
            ],
            cwd=ROOT,
            check=True,
        )
        (plan,) = products.glob("*.xctestrun")
        # An app launched while its simulator is still starting fails with "No such process".
        for udid in udids:
            subprocess.run(
                ["xcrun", "simctl", "bootstatus", udid, "-b"],
                check=False,
                stdout=subprocess.DEVNULL,
            )
        for number, (udid, group) in enumerate(zip(udids, groups)):
            if wanted or number < len(groups) - 1:
                which = [PREFIX + suite for suite in group]
            else:
                which = [
                    f"-skip-testing:UnfoldTests/{suite}"
                    for other in groups[:-1]
                    for suite in other
                ]
            with open(logs / f"{number}.log", "w") as log:
                runs.append(
                    subprocess.Popen(
                        [
                            "xcodebuild",
                            "test-without-building",
                            "-xctestrun",
                            str(plan),
                            "-destination",
                            f"id={udid}",
                            "-resultBundlePath",
                            str(logs / f"{number}.xcresult"),
                            *which,
                        ],
                        cwd=ROOT,
                        stdout=log,
                        stderr=subprocess.STDOUT,
                    )
                )
        began = time.monotonic()
        while any(run.poll() is None for run in runs):
            time.sleep(0.5)
        for number in range(len(runs)):
            print((logs / f"{number}.log").read_text(errors="replace"))
        results = [
            suites_in(logs / f"{number}.xcresult") for number in range(len(runs))
        ]
    finally:
        for run in runs:
            if run.poll() is None:
                run.terminate()
                run.wait()
        for udid in started:
            subprocess.run(
                ["xcrun", "simctl", "shutdown", udid],
                check=False,
                stderr=subprocess.DEVNULL,
            )
        shutil.rmtree(logs, ignore_errors=True)
    failed = any(run.returncode for run in runs)
    seen = [name for result in results for name in result]
    tests = sum(len(cases) for result in results for cases in result.values())
    times.update(
        {name: sum(cases) for result in results for name, cases in result.items()}
    )
    for name in sorted(set(suites) | set(seen)):
        if seen.count(name) != 1:
            print(f"test_app_split: {name} ran {seen.count(name)} times")
            failed = True
    print(
        f"test_app_split: {tests} tests in {len(seen)} suites on {len(runs)} simulators in {time.monotonic() - began:.0f} s: {'failed' if failed else 'passed'}"
    )
    if not failed:
        TIMES.parent.mkdir(parents=True, exist_ok=True)
        TIMES.write_text(json.dumps(times, indent=1, sort_keys=True))
    return 1 if failed else 0


def stop(*_):
    signal.signal(
        signal.SIGTERM, signal.SIG_IGN
    )  # The simulators are shut down in peace.
    sys.exit(143)


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, stop)
    sys.exit(main(sys.argv[1], int(sys.argv[2]), sys.argv[3:]))

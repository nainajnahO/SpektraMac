#!/usr/bin/env python3
"""Records the cost tests' baselines (UITests/CostTests.swift) for this Mac, in place of those there, from a run of
the Slow plan: tools/cost-baselines.py <the Logs folder tools/test.sh --slow printed>/Slow.log

Xcode keeps a performance test's baselines per Mac, in SpektraMac.xcodeproj/xcshareddata/xcbaselines, and sets
them from a run in its editor. That run is the scheme's Debug build, unoptimized, not the Release build the gate
runs, so this writes them from the gate's own log instead: each measurement's average, with the limits below.
"""
import plistlib
import re
import subprocess
import sys
import uuid
from pathlib import Path

# Each metric's most regression over its baseline, and most relative standard deviation over a test's five
# iterations, in percent: Xcode fails the test past either. Above what each varied by between runs and between
# iterations, and under what a second preview render at each step of a slider added (CONTRIBUTING.md, What each
# action costs). Xcode names the CPU metrics for the app's bundle id, which is the gate's copy's,
# nainajnahO.SpektraMac.Tests: run from Xcode, the tests' app has none of these baselines (#432).
LIMITS = {
    "com.apple.dt.XCTMetric_CPU-nainajnahO.SpektraMac.Tests.instructions_retired": (10, 20),
    "com.apple.dt.XCTMetric_CPU-nainajnahO.SpektraMac.Tests.cycles": (15, 20),
    "com.apple.dt.XCTMetric_CPU-nainajnahO.SpektraMac.Tests.time": (30, 20),
    "nainajnahO.SpektraMac.energy": (25, 25),
    "nainajnahO.SpektraMac.gpuTime": (30, 35),
}
# A drag renders a preview each time the last one is done while the pointer moves, so how many depends on timing:
# its instructions read up to 11 % over its baseline in five runs, where the step's held within 1 %.
LIMITS_OF_A_DRAG = {"com.apple.dt.XCTMetric_CPU-nainajnahO.SpektraMac.Tests.instructions_retired": (20, 20)}
# Under 10 ms, an action's GPU time isn't a render: there's nothing to hold, and its spread is most of it.
LEAST_GPU_TIME = 0.01
TARGET = "5E0000000000000000000065"  # SpektraMacUITests

MEASURED = re.compile(r"-\[SpektraMacUITests\.(\w+) (\w+)\]' measured \[[^]]+\] average: ([0-9.]+),"
                      r".*performanceMetricID:([^,]+),")


def sysctl(name):
    return subprocess.run(["sysctl", "-n", name], capture_output=True, text=True, check=True).stdout.strip()


if len(sys.argv) != 2:
    sys.exit("usage: tools/cost-baselines.py <the Logs folder tools/test.sh --slow printed>/Slow.log")
classes = {}
with open(sys.argv[1], encoding="utf-8", errors="replace") as log:
    for line in log:
        if not (match := MEASURED.search(line)):
            continue
        name, test, average, metric = match.groups()
        if metric.endswith(".gpuTime") and float(average) < LEAST_GPU_TIME:
            continue
        regression, deviation = (LIMITS_OF_A_DRAG if test == "testCostOfASliderDrag" else {}).get(metric, LIMITS[metric])
        classes.setdefault(name, {}).setdefault(f"{test}()", {})[metric] = {
            "baselineAverage": float(average),
            "baselineIntegrationDisplayName": "Local Baseline",
            "maxPercentRegression": float(regression),
            "maxPercentRelativeStandardDeviation": float(deviation),
        }
if not classes:
    sys.exit(f"No measurements in {sys.argv[1]}")

# The Mac as Xcode describes it: a baseline applies on a Mac described the same. Apple silicon has no clock
# speeds to give.
model, cpu = sysctl("hw.model"), sysctl("machdep.cpu.brand_string")
packages = int(sysctl("hw.packages"))
destination = str(uuid.uuid5(uuid.NAMESPACE_URL, f"{model} {cpu}")).upper()
info = {"runDestinationsByUUID": {destination: {
    "localComputer": {
        "busSpeedInMHz": 0,
        "cpuCount": packages,
        "cpuKind": cpu,
        "cpuSpeedInMHz": 0,
        "logicalCPUCoresPerPackage": int(sysctl("hw.logicalcpu")) // packages,
        "modelCode": model,
        "physicalCPUCoresPerPackage": int(sysctl("hw.physicalcpu")) // packages,
        "platformIdentifier": "com.apple.platform.macosx",
    },
    "targetArchitecture": "arm64",
}}}
folder = Path(__file__).resolve().parent.parent / "SpektraMac.xcodeproj/xcshareddata/xcbaselines" / f"{TARGET}.xcbaseline"
folder.mkdir(parents=True, exist_ok=True)
for old in folder.glob("*.plist"):
    old.unlink()
with open(folder / "Info.plist", "wb") as file:
    plistlib.dump(info, file)
with open(folder / f"{destination}.plist", "wb") as file:
    plistlib.dump({"classNames": classes}, file)
tests = sum(len(tests) for tests in classes.values())
measurements = sum(len(metrics) for tests in classes.values() for metrics in tests.values())
print(f"{measurements} baselines of {tests} tests for {model} ({cpu}), in {folder}")

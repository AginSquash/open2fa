#!/usr/bin/env python3
"""Run UI tests on disposable simulators, verify every result and report line coverage."""

import argparse
import collections
import contextlib
import datetime
import json
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
from typing import NamedTuple

ROOT = Path(__file__).resolve().parents[1]
SCHEME = "open2faUITests"
DERIVED_DATA = ROOT / ".build/ui-derived-data"
DISK_RESERVE = 1024 ** 3
TEST_START = re.compile(r"^Test Case '-\[[^.]+\.(\w+) (\w+)\]' started(?: \(Iteration \d+ of \d+\))?\.")
# Regular landscape width is required for the rotation test. The SE also exercises
# the shortest keyboard viewport and a screen with no bottom safe area.
DEVICES = {
    "phone": ("iPhone-17-Pro-Max", "iPhone-16-Pro-Max", "iPhone-15-Pro-Max"),
    "small": ("iPhone-SE-3rd-generation",),
    "ipad": ("iPad-Pro-11-inch-M4-8GB", "iPad-Pro-11-inch-M4-16GB", "iPad-Pro-11-inch-4th-generation"),
    "duo": ("iPhone-Duo",),
}
DEVICES["motion"] = DEVICES["phone"]
EXTRA_CASES = {
    "motion": ("AddAccountUITests/testScannerResultOffersConfirmationBeforeAdding",),
    # The scanner video runs first on this same phone, for ten checks total.
    "smoke": (
        "PersistenceUITests/testNewVaultPreservesMaskingAndAdvancedCounterAcrossColdLaunch",
        "AccessUITests/testChangePasswordThenRelockRejectsOldPasswordAndRetainsAccounts",
        "AddAccountUITests/testManualAdvancedParametersPersistAfterSaving",
        "CloudUITests/testCloudRestoreWrongPasswordCancelAndChooseAgain",
        "LayoutUITests/testCopyFromSearchKeepsMatchedAccountAndFeedbackVisibleAtLargestTextSize",
        "LayoutUITests/testTimerChangesCodeWithoutMovingNeighbors",
        "MoreUITests/testAccountDetailMetadataPinAndDelete",
        "PhotoPickerUITests/testChooseQRFromPhotoLibrary",
        "TransferUITests/testRenderedTransferQRIncludesTheAdvancedCounterAndRestoresIt",
    ),
    "small": ("LayoutUITests", "DesktopLayoutUITests", "MoreUITests/testMigrationPasswordFollowsKeyboard",
              "AccessUITests/testEmptyVaultOffersAddingOnlyAfterTheReadCompletes",
              "MoreUITests/testSwipeFavoriteAndCopyAtEndOfListKeepRowsStable",
              "ScenariosUITests/testU1Onboarding", "CloudUITests/testCloudDeleteLeavesNoRemoteVaultToRestore",
              "AddAccountUITests/testManualAdvancedParametersPersistAfterSaving",
              "EditingUITests/testCompactSearchShortcutLeavesTheCaretInTheOpenForm",
              "TransferUITests/testDocumentRestoreRejectsWrongPasswordAndUsesNewVaultPassword",
              "PersistenceUITests/testNewVaultPreservesMaskingAndAdvancedCounterAcrossColdLaunch"),
    "ipad": ("WorkspaceUITests", "ClipboardUITests/testCopyInsideSearchLeavesTheSelectedTextOnTheClipboard",
             "AccessUITests/testPopulatedVaultIsNeverPresentedAsEmptyDuringSlowReads",
             "LayoutUITests/testLargeVaultSearchOnlyAdvancesTheMatchingCounter",
             "LayoutUITests/testLastAccountStaysAboveCopyFeedbackAtLargestTextSize",
             "MoreUITests/testUnreadableVaultDoesNotInviteFirstAccount",
             "MoreUITests/testResetFiltersRestoresReadableAccounts"),
    # This compact display has a separate simulator runtime and system side strip.
    # Keep it optional so the standard matrix also works with older Xcode versions.
    "duo": (
        "AccessUITests/testPasswordVisibilityAndFailedLoginClearTheField",
        "AccessUITests/testTouchIDRetryFromPasswordModeUnlocksTheExpectedVault",
        "AccessUITests/testUnreadableLegacyRecordStopsUpgradeAndKeepsVaultLocked",
        "AddAccountUITests/testCameraDeniedOffersSettingsAndManualEntry",
        "AddAccountUITests/testManualAdvancedParametersPersistAfterSaving",
        "AddAccountUITests/testScannerFailureResetsTorchAndRetryAcceptsOnlyTheNextResult",
        "AddAccountUITests/testScannerResultOffersConfirmationBeforeAdding",
        "CloudUITests/testCloudRestoreWrongPasswordCancelAndChooseAgain",
        "CloudUITests/testLostPasswordChangeReplyRecoversOnNextUnlock",
        "CloudUITests/testOrphanedCloudAccountsCannotBeRestoredAsAnEmptyVault",
        "LayoutUITests/testAccessibilityAuditInDarkMode",
        "LayoutUITests/testAccessibilityAuditOfCoreControls",
        "LayoutUITests/testAccessibilityAuditOfWelcomeAndRestoreChoices",
        "LayoutUITests/testCopyFromSearchKeepsMatchedAccountAndFeedbackVisibleAtLargestTextSize",
        "LayoutUITests/testDarkLargeTextCodesAndKeyboardLeaveControlsReachable",
        "LayoutUITests/testLargeTextScannerControlsAndTorchAfterPhotos",
        "LayoutUITests/testScannerLegibilityOnBrightAndDarkBackgrounds",
        "LayoutUITests/testLargeVaultSearchOnlyAdvancesTheMatchingCounter",
        "LayoutUITests/testLastAccountStaysAboveCopyFeedbackAtLargestTextSize",
        "LayoutUITests/testManualEntryAcceptsTapsAboveTheAccountField",
        "LayoutUITests/testMaximumPeriodLeavesRoomForTitleAndCopyFeedbackAtLargestTextSize",
        "LayoutUITests/testQRConfirmationAcceptsTapsAboveTheServiceField",
        "LayoutUITests/testReturningFromSettingsKeepsSearchAndClearAboveTheKeyboard",
        "LayoutUITests/testRussianPasswordGuidanceWrapsAtLargestTextSize",
        "LayoutUITests/testWelcomeAndRestoreWithLargestRussianText",
        "MoreUITests/testU11LockTimeout",
        "PersistenceUITests/testNewVaultPreservesMaskingAndAdvancedCounterAcrossColdLaunch",
        "ScenariosUITests/testOnboardingWelcomeAndRestoreSheet",
        "ScenariosUITests/testU1Onboarding",
        "ScenariosUITests/testU2PasswordLogin",
        "ScenariosUITests/testU3Biometrics",
    ),
}


def xcrun(*args, timeout=None):
    return subprocess.check_output(["xcrun", *args], text=True, timeout=timeout).strip()


def choose_runtime(request, profiles):
    candidates = []
    for runtime in json.loads(xcrun("simctl", "list", "-j", "runtimes"))["runtimes"]:
        if not runtime["isAvailable"] or not runtime["name"].startswith("iOS "):
            continue
        version = tuple(map(int, runtime["version"].split(".")))
        if request and request not in (runtime["version"], runtime["name"][4:]):
            continue
        types = {t["identifier"].split(".")[-1]: t["identifier"] for t in runtime["supportedDeviceTypes"]}
        devices = {p: next((types[d] for d in DEVICES[p] if d in types), None) for p in profiles}
        if all(devices.values()):
            candidates.append((version, runtime["identifier"], devices))
    if not candidates:
        raise RuntimeError(f"No installed iOS {request or ''} runtime supports {', '.join(profiles)}")
    return max(candidates, key=lambda item: item[0])[1:]


@contextlib.contextmanager
def simulator(profile, device, runtime):
    check_space(ROOT)
    udid = xcrun("simctl", "create", f"Open2FA-{profile}-{os.getpid()}", device, runtime)
    try:
        print(f"\n{profile}  {device.split('.')[-1]}  {udid}", flush=True)
        xcrun("simctl", "bootstatus", udid, "-b", timeout=600)
        if profile == "phone":
            print("  Preparing two test images in Photos", flush=True)
            with tempfile.TemporaryDirectory() as folder:
                photo = Path(folder) / "Open2FA-Sample.png"
                stripes = Path(folder) / "Open2FA-NoQR.png"
                xcrun("swift", ROOT / "scripts/photo-fixture.swift", photo, stripes)
                xcrun("simctl", "addmedia", udid, photo, stripes, timeout=600)
        yield udid
    finally:
        try:
            subprocess.run(["xcrun", "simctl", "shutdown", udid], stderr=subprocess.DEVNULL, timeout=120)
        finally:
            xcrun("simctl", "delete", udid, timeout=180)


@contextlib.contextmanager
def record_transition(udid, output):
    """Record only the disposable scanner simulator, never the Mac screen."""
    if not udid:
        raise ValueError("Recording requires a simulator")
    video = output / "scanner.mp4"
    with (output / "recording.log").open("w") as log, subprocess.Popen(
        ["xcrun", "simctl", "io", udid, "recordVideo", "--codec=h264", video],
        stdout=log, stderr=subprocess.STDOUT
    ) as process:
        try:
            yield
        finally:
            process.send_signal(signal.SIGINT)  # Finalize the MP4 container.
            try:
                process.wait(timeout=45)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()


def scanner_transition(frames):
    # Locate the simulated black viewfinder and the white confirmation cards
    # with a dark Add button. Exclude launch and dismissal frames.
    start = end = None
    streak = 0
    for index, frame in enumerate(frames):
        if 180 <= frame["dark"] < 200 and frame["lowerDark"] > 55:
            streak += 1
            if streak >= 3:
                start = index
        else:
            streak = 0
        if start is not None and frame["upperWhite"] > 75 and frame["lowerDark"] >= 4:
            end = index
            break
    if start is None or end is None or end - start < 5:
        raise ValueError("No complete transition from the scanner to the confirmation form")
    # Simulator video has a variable frame rate. A frame remains visible until
    # the next timestamp, so a dropped frame must not reset the blank duration.
    blank, longest = 0.0, 0.0
    for i in range(start, end):
        if frames[i]["lowerWhite"] >= 68:  # At least 68 of 70 samples in the lower 35%.
            blank += frames[i + 1]["time"] - frames[i]["time"]
            longest = max(longest, blank)
        else:
            blank = 0.0
    return {"start": round(frames[start]["time"], 3), "end": round(frames[end]["time"], 3),
            "frames": end - start, "blankMS": round(longest * 1000), "limitMS": 80}


def discard_raw_profiles(udids):
    """Keep the archives and merged coverage, drop temporary counters from this run only."""
    if "OPEN2FA_DERIVED_DATA" in os.environ:
        return
    for udid in udids:
        if not re.fullmatch(r"[a-fA-F0-9-]{36}", udid):
            continue
        directory = DERIVED_DATA / "Build/ProfileData" / udid
        try:
            merged = directory / "Coverage.profdata"
            if directory.resolve() != directory or not merged.is_file() or merged.is_symlink():
                continue
            for raw in directory.glob("*.profraw"):
                if raw.is_file() and not raw.is_symlink():
                    raw.unlink()
        except OSError as error:
            print(f"Warning: could not clean up raw coverage. {error}", file=sys.stderr)


def check_space(folder):
    """Leave room to finalize an interrupted xcresult and remove the simulator."""
    for path in {folder, Path.home()}:
        free = shutil.disk_usage(path).free
        if free < DISK_RESERVE:
            raise RuntimeError(f"Only {free // (1024 ** 2)} MiB free on the volume containing {path}. "
                               "Stopping UI tests to preserve 1 GiB of free space.")


def run_build(args, output, required=True):
    print(f"  {output.name}", flush=True)
    check_space(output.parent)
    # A full simulator can stop emitting XCTest output. Write directly to the
    # log so that a blocking readline cannot prevent a disk check or cleanup.
    with output.open("wb") as log, output.open("rb") as reader, subprocess.Popen(
        ["xcodebuild", *args], stdout=log, stderr=subprocess.STDOUT
    ) as process:
        pending = b""
        try:
            while True:
                try:
                    status = process.wait(timeout=2)
                except subprocess.TimeoutExpired:
                    check_space(output.parent)
                    status = None
                *lines, pending = (pending + reader.read()).split(b"\n")
                if status is not None and pending:
                    lines.append(pending)
                for raw in lines:
                    line = raw.decode(errors="replace")
                    if (": error:" in line or line.startswith(("error:", "** "))
                            or ("Test Case " in line and " started." not in line)):
                        print(line.rstrip(), flush=True)
                if status is not None:
                    break
        finally:
            if process.poll() is None:
                process.send_signal(signal.SIGINT)
                try:
                    process.wait(timeout=15)
                except subprocess.TimeoutExpired:
                    process.kill()
    if status and required:
        raise RuntimeError(f"xcodebuild exited with {status}. See {output}")
    return status


def source_tests(platform):
    """Cross-check the project's one XCTest suite per *UITests.swift file convention."""
    names = set()
    for path in (ROOT / SCHEME).rglob("*UITests.swift"):
        source = path.read_text()
        catalyst = re.search(r"^#if\s+targetEnvironment\(macCatalyst\)", source, re.MULTILINE)
        if bool(catalyst) != (platform == "mac"):
            continue
        methods = re.findall(r"^\s*func\s+(test\w+)\s*\(\s*\)", source, re.MULTILINE)
        names.update(f"{path.stem}/{name}" for name in methods)
    return names


def discover(path, platform=None):
    plan = json.loads(path.read_text())
    if plan.get("errors") or any(p.get("disabledTests") for p in plan["values"]):
        raise RuntimeError(f"Xcode reported disabled tests or discovery errors. See {path}")
    # Flat enumeration also contains the abstract XCTestCase helper without a method.
    names = {t["identifier"].removeprefix(SCHEME + "/").removesuffix("()")
             for p in plan["values"] for t in p["enabledTests"] if t["identifier"].count("/") == 2}
    if not names:
        raise RuntimeError("Xcode did not discover any UI tests")
    if platform:
        missing = source_tests(platform) - names
        if missing:
            raise RuntimeError(f"UI tests missing from Xcode discovery for {platform}: {', '.join(sorted(missing))}")
    return names


def selection(profile, all_tests):
    if profile == "mac":
        return all_tests, []
    if profile == "phone":
        return {t for t in all_tests if not t.startswith("WorkspaceUITests/")}, [
            f"-skip-testing:{SCHEME}/WorkspaceUITests"]
    names = set()
    for selector in EXTRA_CASES[profile]:
        matches = {t for t in all_tests if t == selector or t.startswith(selector + "/")}
        if not matches:
            raise RuntimeError(f"Unknown test selection {selector}")
        names.update(matches)
    return names, [f"-only-testing:{SCHEME}/{s}" for s in EXTRA_CASES[profile]]


def cases(nodes, show_failure):
    for node in nodes:
        if node["nodeType"] == "Test Case":
            status = node["result"]
            if status != "Passed" and show_failure:
                # Surface the first assertion, leaving full UI hierarchies in the bundle.
                for child in node.get("children", []):
                    if child.get("nodeType") != "Failure Message":
                        continue
                    location = child.get("sourceLocation") or {}
                    if location.get("filePath") and location.get("lineNumber"):
                        status += f" · {Path(location['filePath']).name}:{location['lineNumber']}"
                    message = (child.get("name") or "").strip().partition("\n")[0]
                    if message:
                        status += " · " + message[:240]
                    break
            yield node["nodeIdentifier"].removesuffix("()"), status
        yield from cases(node.get("children", []), show_failure)


def verify(bundle, expected):
    result = json.loads(xcrun("xcresulttool", "get", "test-results", "tests", "--path", bundle, "--compact"))
    actual = list(cases(result["testNodes"], show_failure=Path(bundle).stem in DEVICES))
    successes = {test for test, status in actual if status == "Passed"}
    errors = [f"{test} {status}" for test, status in actual if status != "Passed"]
    errors += [f"{test} missing" for test in sorted(expected - {name for name, _ in actual})]
    errors += [f"{test} unexpected" for test in sorted(successes - expected)]
    if not actual:
        errors.append("No UI tests ran")
    return successes, errors


class UIInventory(NamedTuple):
    bodies: dict
    render_methods: dict
    declared: set
    unused: set


def ui_inventory():
    """Track SwiftUI declarations individually, including multiple views in one file."""
    app = ROOT / "open2fa"
    bodies, methods = {}, {}
    prefix = r"^\s*(?:@\w+\s+)?(?:(?:public|private|internal|fileprivate|nonisolated)\s+)*"
    declaration = re.compile(prefix + r"var\s+body\s*:\s*some\s+(?:SwiftUI\.)?View\b")
    render = re.compile(prefix + r"func\s+(?:body\s*\(\s*content\s*:|makeBody\s*\(\s*configuration\s*:|"
                                 r"path\s*\(\s*in\s+\w+\s*:\s*CGRect\s*\)\s*->\s*Path\b)")
    for source in sorted(app.rglob("*.swift")):
        for line, text in enumerate(source.read_text().splitlines(), 1):
            if declaration.match(text):
                bodies[f"{source.relative_to(ROOT)}:{line}"] = (source, line)
            elif render.match(text):
                methods[f"{source.relative_to(ROOT)}:{line}"] = (source, line)
    if not bodies:
        raise RuntimeError("No SwiftUI view bodies found")
    # This is a static consistency check. A reference is not proof of interaction.
    identifiers = (app / "DesignSystem/AccessibilityID.swift").read_text()
    declared = set(re.findall(r"^\s*static\s+(?:let|var|func)\s+(\w+)", identifiers, re.MULTILINE))
    referenced = set()
    for source in (ROOT / SCHEME).rglob("*.swift"):
        referenced.update(re.findall(r"\b(?:A11y|AccessibilityID)\.(\w+)", source.read_text()))
    if not declared:
        raise RuntimeError("No shared accessibility identifiers found")
    return UIInventory(bodies, methods, declared, declared - referenced)


def identifier_lookups(source, logs):
    """Map resolved XCTest queries back to controls, omitting raw account labels.

    An existence check or an identifier in a diagnostic hierarchy is insufficient.
    Count a Find or interaction in a passed test. A lookup does not prove a tap.
    """
    fixed = dict(re.findall(r'^\s*static let (\w+) = "([^"]+)"', source, re.MULTILINE))
    templates = dict(re.findall(r'^\s*static func (\w+)\b[^"\n]*"([^"]+)"', source, re.MULTILINE))
    by_value = collections.defaultdict(set)
    activity = re.compile(r"^\s*t\s*=\s*[0-9.]+s\s+(?:Find the |Tap |Press |Swipe )")
    for path, passed in logs:
        test = None
        with path.open() as log:
            for line in log:
                if match := TEST_START.match(line):
                    test = "/".join(match.groups())
                elif line.startswith("Test Case "):
                    test = None
                elif test in passed and activity.match(line):
                    for queried in re.findall(r'"([^"]+)"', line):
                        by_value[queried].add(test)

    results = {}
    for name, value in fixed.items():
        if name.endswith("Prefix"):
            matches = [key for key in by_value if key != value and key.startswith(value)]
        else:
            matches = [value, value + "-Increment", value + "-Decrement"]
        results[name] = sorted({test for key in matches for test in by_value.get(key, ())})
    for name, template in templates.items():
        parts = re.split(r"\\\(\w+\)", template)
        pattern = re.compile(".*".join(map(re.escape, parts)))
        # A fixed ID such as filter.all must not count as a dynamic filter tag.
        matches = [key for key in by_value.keys() - fixed.values() if pattern.fullmatch(key)]
        results[name] = sorted({test for key in matches for test in by_value[key]})
    return results


def coverage(bundles, output, full, inventory):
    # The same source line can be counted several times by SwiftUI specializations.
    # Merge actual per-line hits across devices without summing these duplicates.
    executable = collections.defaultdict(set)
    hits = collections.defaultdict(set)
    for bundle in bundles:
        archive = json.loads(xcrun("xccov", "view", "--archive", "--json", bundle))
        for filename, rows in archive.items():
            source = Path(filename).resolve()
            if not source.is_relative_to(ROOT / "open2fa"):
                continue
            for row in rows:
                if row["isExecutable"]:
                    executable[source].add(row["line"])
                    if row.get("executionCount", 0) > 0:
                        hits[source].add(row["line"])

    views = sorted((ROOT / "open2fa/Views").rglob("*.swift"))
    missing = [str(p.relative_to(ROOT)) for p in views if not hits[p]]
    bodies, methods, declared, unused = inventory
    missed = [name for name, (source, line) in bodies.items() if line not in hits[source]]
    missed_methods = [name for name, (source, line) in methods.items() if line not in hits[source]]
    print(f"\nSwiftUI bodies executed  {len(bodies) - len(missed)}/{len(bodies)}")
    print(f"Modifiers, button styles and shapes executed  {len(methods) - len(missed_methods)}/{len(methods)}")
    print(f"View files with executed code  {len(views) - len(missing)}/{len(views)}")
    print(f"Shared IDs referenced by tests (static)  {len(declared) - len(unused)}/{len(declared)}")
    metrics = {"swiftuiBodies": {"total": len(bodies), "missed": missed},
               "renderMethods": {"total": len(methods), "missed": missed_methods},
               "viewFiles": {"total": len(views), "missed": missing},
               "staticIDReferences": {"total": len(declared), "unreferenced": sorted(unused)}}
    for title, files in [("View lines", views), ("App lines", executable)]:
        total = sum(len(executable[p]) for p in files)
        count = sum(len(hits[p]) for p in files)
        if not total:
            raise RuntimeError(f"No coverage data for {title}")
        metrics[title] = {"hit": count, "executable": total}
        print(f"{title}  {count}/{total} ({count / total:.2%})")
    report = {str(p.relative_to(ROOT)): {"hit": len(hits[p]), "executable": len(executable[p]),
                                         "missed": sorted(executable[p] - hits[p])} for p in sorted(executable)}
    (output / "coverage.json").write_text(json.dumps(report, indent=2) + "\n")
    errors = [f"Unexecuted SwiftUI body at {p}" for p in missed]
    errors += [f"Unexecuted SwiftUI rendering method at {p}" for p in missed_methods]
    errors += [f"No view coverage for {p}" for p in missing]
    errors += [f"No test references A11y.{key}" for key in sorted(unused)]
    return metrics, errors if full else []


@contextlib.contextmanager
def destination(profile, devices, runtime):
    if profile == "mac":
        # Separate bundle IDs, no live iCloud/App Group entitlements and no registration
        # of this Mac in an app provisioning profile. XCTest still requires a local identity.
        print("\nMac Catalyst will use the foreground window and keyboard.", flush=True)
        settings = ["-destination", "platform=macOS,variant=Mac Catalyst",
                    "CODE_SIGN_STYLE=Manual", "CODE_SIGN_IDENTITY=Apple Development",
                    "PRODUCT_BUNDLE_IDENTIFIER=com.vladvrublevsky.tests.$(PRODUCT_NAME:rfc1034identifier)",
                    "CODE_SIGN_ENTITLEMENTS=", "PROVISIONING_PROFILE_SPECIFIER="]
        team = os.environ.get("OPEN2FA_MAC_TEAM")
        if not team:
            project = json.loads(subprocess.check_output(
                ["plutil", "-convert", "json", "-o", "-", "open2fa.xcodeproj/project.pbxproj"]))
            teams = {obj.get("buildSettings", {}).get("DEVELOPMENT_TEAM")
                     for obj in project["objects"].values()} - {"", None}
            if len(teams) != 1:
                raise RuntimeError("Set OPEN2FA_MAC_TEAM to the team of the local Apple Development identity")
            team = teams.pop()
        yield settings + ["DEVELOPMENT_TEAM=" + team], None
    else:
        with simulator(profile, devices[profile], runtime) as udid:
            yield ["-destination", "platform=iOS Simulator,id=" + udid], udid


def build_and_discover(command, output, platform):
    run_build(command + ["build-for-testing"], output / f"{platform}-build.log")
    path = output / f"{platform}-tests.json"
    run_build(command + ["-enumerate-tests", "-test-enumeration-format", "json",
                         "-test-enumeration-style", "flat", "-test-enumeration-output-path",
                         str(path), "test-without-building"], output / f"{platform}-discovery.log")
    return discover(path, platform)


def simulator_images(bundle, profile, passed):
    """Keep only deliberate capture() snapshots. Mac diagnostics can contain the user's desktop."""
    if profile not in DEVICES or not passed:
        return []
    images = []
    with tempfile.TemporaryDirectory() as folder:
        root = Path(folder)
        xcrun("xcresulttool", "export", "attachments", "--path", bundle, "--output-path", root)
        manifest = root / "manifest.json"
        if not manifest.is_file():
            return []
        for case in json.loads(manifest.read_text()):
            test = case["testIdentifier"].removesuffix("()")
            if test not in passed:
                continue
            for item in sorted(case["attachments"], key=lambda a: a.get("timestamp", 0)):
                label = item.get("suggestedHumanReadableName", "").split("_", 1)[0]
                filename = item.get("exportedFileName", "")
                if not re.fullmatch(r"Review-[\w-]+", label) or not re.fullmatch(r"[\w-]+\.png", filename):
                    continue
                relative = f"screenshots/{profile}-{len(images) + 1}.png"
                dest = bundle.parent / relative
                dest.parent.mkdir(exist_ok=True)
                shutil.copyfile(root / filename, dest)
                images.append({"test": test, "title": label.removeprefix("Review-"), "path": relative})
    return images


def write_report(output, summary, lookups):
    """Keep the report usable directly from disk, including downloaded CI artifacts."""
    template = Path(__file__).with_name("ui-report.html").read_text()
    report = {"summary": summary, "controls": lookups}
    lines = output / "coverage.json"
    if lines.is_file():
        prefix = "open2fa/Views/"
        report["views"] = {name.removeprefix(prefix): info for name, info in json.loads(lines.read_text()).items()
                           if name.startswith(prefix)}
    data = json.dumps(report).replace("<", r"\u003c")
    (output / "report.html").write_text(template.replace("__REPORT__", data))


def profile_groups(only, include_mac):
    # Record before the first full iPhone run, while the simulator is clean.
    # This avoids booting and provisioning another large phone solely for capture.
    if only == "smoke":
        return {"phone": ("motion", "smoke")}
    if only:
        return {only: (only,)}
    groups = {"mac": ("mac",)} if include_mac else {}
    groups.update(phone=("motion", "phone"), small=("small",), ipad=("ipad",))
    return groups


def transition_failures(udid, started, test_log):
    """Match transient presentation issues on our simulator to the active XCUITest."""
    presentation = ('subsystem == "com.apple.UIKit" AND '
                    '(category == "Presentation" OR category == "UISplitViewController") AND '
                    'eventMessage CONTAINS[c] "to present" AND '
                    '(eventMessage CONTAINS[c] "already presenting" OR eventMessage CONTAINS[c] "not in a window" '
                    'OR eventMessage CONTAINS[c] "not in the window hierarchy")')
    missing_card = 'subsystem == "open2fa.ui-tests" AND category == "MissingAccount"'
    predicate = f'process == "open2fa" AND (({presentation}) OR ({missing_card}))'
    # Never read the Mac log. Discard system addresses and raw messages after matching.
    if not udid:
        raise ValueError("A simulator is required for UIKit diagnostics")
    output = subprocess.check_output(["xcrun", "simctl", "spawn", udid, "log", "show", "--style", "compact",
                                      "--start", started.strftime("%Y-%m-%d %H:%M:%S%z"), "--predicate", predicate],
                                     text=True, stderr=subprocess.PIPE, timeout=60)
    events = re.findall(r"^(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\.\d+ .*?"
                        r"\[(com\.apple\.UIKit:|open2fa\.ui-tests:MissingAccount\])", output, re.MULTILINE)
    starts = []
    timeouts = set()
    active = "unknown test"
    for line in test_log.read_text(errors="replace").splitlines():
        if match := TEST_START.match(line):
            active = "/".join(match.groups())
        elif "Start Test at " in line:
            starts.append((line.partition("Start Test at ")[2][:19], active))
        elif "App animations complete notification not received" in line:
            timeouts.add(active)
    errors = [f"{test} XCTest timed out waiting for animations" for test in sorted(timeouts)]
    for (stamp, event), count in sorted(collections.Counter(events).items()):
        test = next((name for time, name in reversed(starts) if time <= stamp), "unknown test")
        if event.startswith("open2fa"):
            errors.append(f"{test} Unexpected 'Account not found' screen at {stamp}")
        else:
            errors.append(f"{test} UIKit could not present a view ({count} messages at {stamp})")
    return errors


def execute_profile(profile, tests, command, device, udid, output):
    expected, flags = selection(profile, tests)
    print(f"  {profile}  {len(expected)} tests", flush=True)
    bundle = output / f"{profile}.xcresult"
    started = time.monotonic()
    log_start = datetime.datetime.now().astimezone()
    with record_transition(udid, output) if profile == "motion" else contextlib.nullcontext():
        status = run_build(command + flags + ["-test-timeouts-enabled", "YES",
                           "-default-test-execution-time-allowance", "120",
                           "-resultBundlePath", str(bundle), "test-without-building"],
                           output / f"{profile}.log", required=False)
    seconds = round(time.monotonic() - started, 1)
    failures = []
    if status:
        failures.append(f"{profile} xcodebuild exited with {status}")
    try:
        passed, errors = verify(bundle, expected)
    except (subprocess.CalledProcessError, KeyError, ValueError) as error:
        bundle = None
        passed, errors = set(), [f"unreadable test results {error}"]
    failures += [f"{profile} {error}" for error in errors]
    passed &= expected
    result = {"device": device, "seconds": seconds, "ok": not status and not errors,
              "expected": len(expected), "passed": sorted(passed), "notPassed": sorted(expected - passed)}
    if profile != "mac":
        try:
            issues = transition_failures(udid, log_start, output / f"{profile}.log")
        except (OSError, ValueError, subprocess.SubprocessError) as error:
            issues = [f"Could not check UIKit presentation diagnostics. {error}"]
        if issues:
            result["ok"] = False
            failures.extend(f"{profile} {issue}" for issue in issues)
        result["transitionIssues"] = issues
    if profile == "motion":
        try:
            frames = xcrun("swift", ROOT / "scripts/transition-frames.swift", output / "scanner.mp4")
            clip = scanner_transition(json.loads(frames))
            result["transition"] = clip
            print(f"Scanner transition  {clip['frames']} frames, longest blank {clip['blankMS']} ms")
            if clip["blankMS"] >= clip["limitMS"]:
                raise ValueError(f"Blank lower sheet for {clip['blankMS']} ms in scanner.mp4")
        except (OSError, ValueError, KeyError, subprocess.CalledProcessError) as error:
            result["ok"] = False
            failures.append(f"Scanner recording failed verification. {error}")
    try:
        result["images"] = simulator_images(bundle, profile, passed)
    except (OSError, subprocess.CalledProcessError, KeyError, ValueError) as error:
        # The original attachments remain in the result bundle.
        print(f"Warning: could not export {profile} previews. {error}", file=sys.stderr)
    return result, bundle, failures


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--runtime", help="Installed iOS version, for example 26.5. Defaults to the newest compatible runtime.")
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--only", choices=["smoke", *DEVICES, "mac"],
                       help="Run a subset without full-suite coverage checks. Smoke runs ten checks on one iPhone.")
    group.add_argument("--include-mac", action="store_true", help="Also automate the foreground Mac Catalyst app.")
    args = parser.parse_args()
    os.chdir(ROOT)
    if "DEVELOPER_DIR" not in os.environ and Path("/Applications/Xcode.app/Contents/Developer").is_dir():
        os.environ["DEVELOPER_DIR"] = "/Applications/Xcode.app/Contents/Developer"
    groups = profile_groups(args.only, args.include_mac)
    sims = [device for device in groups if device != "mac"]
    runtime, devices = choose_runtime(args.runtime, sims) if sims else (None, {})
    inventory = ui_inventory()
    results = ROOT / ".build/ui-results"
    results.mkdir(parents=True, exist_ok=True)
    output = Path(tempfile.mkdtemp(prefix=datetime.datetime.now().strftime("%Y%m%d-%H%M%S-"), dir=results))
    print(f"Results  {output}\nRuntime  {runtime or 'Mac Catalyst'}", flush=True)
    xcode = subprocess.check_output(["xcodebuild", "-version"], text=True).strip()
    print(xcode, flush=True)
    base = ["-project", "open2fa.xcodeproj", "-scheme", SCHEME, "-parallel-testing-enabled", "NO",
            "-derivedDataPath", os.environ.get("OPEN2FA_DERIVED_DATA", str(DERIVED_DATA)),
            "-enableCodeCoverage", "YES", "-collect-test-diagnostics", "never",
            "-disableAutomaticPackageResolution", "-jobs", "4"]
    if os.environ.get("OPEN2FA_PACKAGES"):
        base += ["-clonedSourcePackagesDirPath", os.environ["OPEN2FA_PACKAGES"]]
    plans = {}
    failures = []
    bundles = []
    executions = {}
    unique = set()
    disposable_ids = []
    for target, profiles in groups.items():
        with destination(target, devices, runtime) as (options, udid):
            if udid:
                disposable_ids.append(udid)
            command = base + options
            platform = "mac" if target == "mac" else "ios"
            if platform not in plans:
                plans[platform] = build_and_discover(command, output, platform)
            device = "Native" if target == "mac" else devices[target].split(".")[-1].replace("-", " ")
            for profile in profiles:
                run, bundle, errors = execute_profile(profile, plans[platform], command, device, udid, output)
                executions[profile] = run
                failures.extend(errors)
                unique.update(run["passed"])
                if bundle:
                    bundles.append(bundle)

    all_tests = set.union(*plans.values())
    if not args.only:
        failures += [f"Never passed {name}" for name in sorted(all_tests - unique)]
    metrics = {}
    lookups = identifier_lookups(
        (ROOT / "open2fa/DesignSystem/AccessibilityID.swift").read_text(),
        [(output / f"{p}.log", set(result["passed"])) for p, result in executions.items()])
    (output / "controls.json").write_text(json.dumps(lookups, indent=2, sort_keys=True) + "\n")
    declared = inventory.declared
    missing = sorted(key for key in declared if not lookups.get(key))
    print(f"Shared IDs in XCTest lookups  {len(declared) - len(missing)}/{len(declared)}")
    if not args.only:
        failures += [f"No XCTest lookup in passing tests for A11y.{key}" for key in missing]
    try:
        metrics, coverage_errors = coverage(bundles, output, full=not args.only, inventory=inventory)
        failures += coverage_errors
    except (RuntimeError, subprocess.CalledProcessError, KeyError, ValueError) as error:
        failures.append(f"Could not read coverage. {error}")
    metrics["controlLookups"] = {"total": len(declared), "missed": missing}
    summary = {"runtime": runtime, "date": datetime.datetime.now().astimezone().isoformat(timespec="minutes"),
               "xcode": xcode.splitlines()[0], "fullSuite": not args.only, "results": executions,
               "distinctPassed": len(unique), "coverage": metrics, "failures": failures}
    (output / "summary.json").write_text(json.dumps(summary, indent=2) + "\n")
    write_report(output, summary, lookups)
    print(f"Distinct tests passed  {len(unique)}" + (f"/{len(all_tests)}" if not args.only else " (partial run)"))
    print(f"Results  {output}")
    print(f"Report  {output / 'report.html'}")
    if failures:
        print("UI checks FAILED", file=sys.stderr)
        print("\n".join(failures), file=sys.stderr)
        return 1
    discard_raw_profiles(disposable_ids)
    print(f"UI checks passed on {', '.join(executions)}")
    return 0


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    try:
        sys.exit(main())
    except (RuntimeError, subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
        sys.exit(str(error))

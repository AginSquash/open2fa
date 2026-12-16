"""Exercise the failure paths of the UI runner without Xcode or a device."""

import contextlib
import datetime
import importlib.util
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch


spec = importlib.util.spec_from_file_location("ui_runner", Path(__file__).with_name("test-ui.py"))
runner = importlib.util.module_from_spec(spec)
spec.loader.exec_module(runner)


class RunnerTests(unittest.TestCase):
    def setUp(self):
        space = patch.object(runner.shutil, "disk_usage")
        self.usage = space.start().return_value
        self.usage.free = runner.DISK_RESERVE + 1
        self.addCleanup(space.stop)

    def test_low_disk_space_stops_before_creating_a_simulator(self):
        self.usage.free = runner.DISK_RESERVE - 1
        with patch.object(runner, "xcrun") as command, self.assertRaisesRegex(RuntimeError, "MiB free"):
            with runner.simulator("phone", "iPhone", "iOS"):
                self.fail("Setup should have stopped")
        command.assert_not_called()

    def test_no_xcode_output_cannot_block_a_low_space_shutdown(self):
        for ignores_interrupt in (False, True):
            with self.subTest(ignores_interrupt=ignores_interrupt), tempfile.TemporaryDirectory() as folder, \
                    patch.object(runner.subprocess, "Popen") as start, contextlib.redirect_stdout(io.StringIO()):
                self.usage.free = runner.DISK_RESERVE
                process = start.return_value.__enter__.return_value
                process.poll.return_value = None

                def wait(timeout):
                    if timeout == 2:
                        self.usage.free = 0
                    elif not ignores_interrupt:
                        return 130
                    raise runner.subprocess.TimeoutExpired("xcodebuild", timeout)

                process.wait.side_effect = wait
                with self.assertRaisesRegex(RuntimeError, "0 MiB free"):
                    runner.run_build([], Path(folder) / "silent.log", required=False)
                process.send_signal.assert_called_once_with(runner.signal.SIGINT)
                self.assertEqual(process.kill.called, ignores_interrupt)

    def test_build_log_and_console_preserve_split_multibyte_lines_and_exit_status(self):
        output = "build details\nTest Case 'пример' passed\n** TEST FAILED **".encode()
        console = io.StringIO()
        with tempfile.TemporaryDirectory() as folder, patch.object(runner.subprocess, "Popen") as start, \
                contextlib.redirect_stdout(console):
            path = Path(folder) / "build.log"
            process = start.return_value.__enter__.return_value
            process.poll.return_value = 65
            split = output.index("п".encode()) + 1

            def wait(timeout):
                stream = start.call_args.kwargs["stdout"]
                first = stream.tell() == 0
                stream.write(output[:split] if first else output[split:])
                stream.flush()
                if first:
                    raise runner.subprocess.TimeoutExpired("xcodebuild", timeout)
                return 65

            process.wait.side_effect = wait
            with self.assertRaisesRegex(RuntimeError, "exited with 65"):
                runner.run_build([], path)
            self.assertEqual(output, path.read_bytes())
            self.assertEqual(console.getvalue().splitlines(), ["  build.log", "Test Case 'пример' passed", "** TEST FAILED **"])
            process.send_signal.assert_not_called()

    def test_only_merged_scratch_data_of_our_simulator_is_removed(self):
        ours = "01234567-ABCD-EF01-2345-6789ABCDEF01"
        other = "01234567-ABCD-EF01-2345-6789ABCDEF02"
        with tempfile.TemporaryDirectory() as folder, patch.dict(runner.os.environ, {}, clear=True), \
                patch.object(runner, "DERIVED_DATA", Path(folder).resolve()):
            root = runner.DERIVED_DATA / "Build/ProfileData"
            for device in [ours, other]:
                (root / device).mkdir(parents=True)
                (root / device / "session.profraw").touch()
            raw = root / ours / "session.profraw"
            merged = root / ours / "Coverage.profdata"
            runner.discard_raw_profiles([ours])
            self.assertTrue(raw.exists())
            merged.touch()
            symlink = root / ours / "link.profraw"
            symlink.symlink_to(root / other / "session.profraw")
            with patch.dict(runner.os.environ, OPEN2FA_DERIVED_DATA=str(root)):
                runner.discard_raw_profiles([ours])
            self.assertTrue(raw.exists())
            runner.discard_raw_profiles([ours])
            self.assertFalse(raw.exists())
            self.assertTrue(merged.exists())
            self.assertTrue(symlink.is_symlink())
            self.assertTrue((root / other / "session.profraw").exists())

    def test_motion_reuses_only_the_disposable_iphone(self):
        groups = runner.profile_groups(None, True)
        self.assertEqual(groups["phone"], ("motion", "phone"))
        self.assertEqual(groups["mac"], ("mac",))
        self.assertEqual([p for p in groups if "motion" in groups[p]], ["phone"])
        self.assertEqual(set(runner.DEVICES) - {"duo"}, {p for batch in groups.values() for p in batch} - {"mac"})
        self.assertNotIn("mac", runner.profile_groups(None, False))
        for profile in [*runner.DEVICES, "mac"]:
            self.assertEqual(runner.profile_groups(profile, False), {profile: (profile,)})

    def test_smoke_checks_are_a_subset_of_the_full_phone_run_with_no_duplicate_cases(self):
        source = runner.source_tests("ios")
        phone, _ = runner.selection("phone", source)
        smoke, flags = runner.selection("smoke", source)
        motion, _ = runner.selection("motion", source)
        self.assertEqual(runner.profile_groups("smoke", False), {"phone": ("motion", "smoke")})
        self.assertFalse(smoke & motion)
        self.assertLess(smoke | motion, phone)
        self.assertEqual(len(smoke | motion), 10)
        self.assertEqual(set(flags), {f"-only-testing:open2faUITests/{test}" for test in smoke})
        self.assertIn("PhotoPickerUITests/testChooseQRFromPhotoLibrary", smoke)

    def test_selects_the_right_runtime_when_the_version_has_two_device_sets(self):
        def runtime(identifier, devices):
            return {"name": "iOS 27.2", "version": "27.2", "isAvailable": True, "identifier": identifier,
                    "supportedDeviceTypes": [{"identifier": "type." + name} for name in devices]}

        matrix = runner.profile_groups(None, False)
        standard = runtime("standard", [runner.DEVICES[k][0] for k in matrix])
        dual = runtime("specific", ["iPhone-Duo"])
        with patch.object(runner, "xcrun", return_value=json.dumps({"runtimes": [dual, standard]})):
            self.assertEqual(runner.choose_runtime(None, matrix)[0], "standard")
            self.assertEqual(runner.choose_runtime("27.2", ["duo"]), ("specific", {"duo": "type.iPhone-Duo"}))
            with self.assertRaises(RuntimeError):
                runner.choose_runtime(None, ["duo", "phone"])
        actual, _ = runner.selection("duo", runner.source_tests("ios"))
        self.assertTrue(actual)
        self.assertTrue(actual.issubset(runner.selection("phone", runner.source_tests("ios"))[0]))

    def test_bad_recording_fails_even_when_the_ui_test_passed(self):
        tests = set(runner.EXTRA_CASES["motion"])
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()), \
                patch.object(runner, "record_transition"), patch.object(runner, "run_build", return_value=0), \
                patch.object(runner, "verify", return_value=(tests, [])), \
                patch.object(runner, "transition_failures", return_value=[]), \
                patch.object(runner, "xcrun", return_value="[]"), patch.object(runner, "simulator_images"):
            result, _, errors = runner.execute_profile("motion", tests, [], "iPhone", "id", Path(folder))
            self.assertEqual(result["passed"], sorted(tests))
            self.assertFalse(result["ok"])
            self.assertIn("No complete transition", errors[0])
            with patch.object(runner, "scanner_transition", return_value={"frames": 60, "blankMS": 500, "limitMS": 80}):
                result, _, errors = runner.execute_profile("motion", tests, [], "iPhone", "id", Path(folder))
            self.assertFalse(result["ok"])
            self.assertIn("500 ms", errors[0])

    def test_ui_conflicts_are_attributed_to_the_current_case_without_raw_log_details(self):
        started = datetime.datetime.fromisoformat("2026-12-15T10:00:00+03:00")
        conflict = ("2026-12-15 10:00:10.040 E open2fa[23:1f0] [com.apple.UIKit:Presentation] "
                    "Attempt to present <PRIVATE> which is already presenting <PRIVATE>\n")
        with tempfile.TemporaryDirectory() as folder, \
                patch.object(runner.subprocess, "check_output", return_value=conflict * 2) as show:
            log = Path(folder) / "phone.log"
            log.write_text("Test Case '-[open2faUITests.Forms testFirst]' started.\n"
                           " t = 0.00s Start Test at 2026-12-15 10:00:00.041\n"
                           " t = 60.00s App animations complete notification not received, will attempt to continue.\n"
                           "Test Case '-[open2faUITests.Forms testSecond]' started (Iteration 1 of 2).\n"
                           " t = 0.00s Start Test at 2026-12-15 10:00:09.042\n")
            with self.assertRaises(ValueError):
                runner.transition_failures(None, started, log)
            show.assert_not_called()
            issues = runner.transition_failures("new-device", started, log)
            self.assertEqual(issues, ["Forms/testFirst XCTest timed out waiting for animations",
                                      "Forms/testSecond UIKit could not present a view (2 messages at 2026-12-15 10:00:10)"])
            argv = show.call_args.args[0]
            self.assertEqual(argv[:6], ["xcrun", "simctl", "spawn", "new-device", "log", "show"])
            self.assertIn("2026-12-15 10:00:00+0300", argv)
            self.assertIn('process == "open2fa"', argv[-1])

    def test_transient_missing_account_fails_even_after_return_to_list(self):
        started = datetime.datetime.fromisoformat("2026-12-15T10:00:00+03:00")
        flash = ("2026-12-15 10:00:07.042 Df open2fa[23:1f0] "
                 "[open2fa.ui-tests:MissingAccount] Account unavailable screen appeared\n")
        with tempfile.TemporaryDirectory() as folder, \
                patch.object(runner.subprocess, "check_output", return_value=flash) as show:
            log = Path(folder) / "phone.log"
            log.write_text("Test Case '-[open2faUITests.EditingUITests testDelete]' started.\n"
                           " t = 0.00s Start Test at 2026-12-15 10:00:00.041\n"
                           "Test Case '-[open2faUITests.EditingUITests testDelete]' passed (10.01 seconds).\n")
            issues = runner.transition_failures("new-device", started, log)
            self.assertEqual(issues, ["EditingUITests/testDelete Unexpected 'Account not found' screen at 2026-12-15 10:00:07"])
            self.assertIn('category == "MissingAccount"', show.call_args.args[0][-1])

    def test_ui_presentation_failure_overrides_passed_tests_only_on_simulators(self):
        tests = {"Forms/testExample"}
        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()), \
                patch.object(runner, "run_build", return_value=0), \
                patch.object(runner, "verify", return_value=(tests, [])), \
                patch.object(runner, "transition_failures", return_value=["Conflict"]) as check, \
                patch.object(runner, "simulator_images"):
            mac, _, errors = runner.execute_profile("mac", tests, [], "Native", None, Path(folder))
            self.assertTrue(mac["ok"])
            self.assertFalse(errors)
            check.assert_not_called()
            phone, _, errors = runner.execute_profile("phone", tests, [], "iPhone", "id", Path(folder))
            self.assertFalse(phone["ok"])
            self.assertEqual(errors, ["phone Conflict"])
            check.side_effect = OSError("no log")
            phone, _, errors = runner.execute_profile("phone", tests, [], "iPhone", "id", Path(folder))
            self.assertFalse(phone["ok"])
            self.assertIn("no log", errors[0])

    def test_scanner_measurement_excludes_launch_and_uses_elapsed_time(self):
        def frame(time, dark=3, upper=15, lower=0, bottom=0):
            return dict(time=time, dark=dark, upperWhite=upper, lowerWhite=lower, lowerDark=bottom)

        camera = [frame(t, dark=192, bottom=70) for t in (3.0, 3.2, 3.3)]
        form = frame(4.5, upper=95, bottom=8)
        launch = [frame(0, lower=70), frame(1.0, lower=70)]
        issue = [frame(3.4), frame(3.5, lower=70), frame(3.51, lower=69), frame(4.0), frame(4.1)]
        clip = runner.scanner_transition(launch + camera + issue + [form])
        self.assertEqual(clip["blankMS"], 500)
        self.assertGreater(clip["blankMS"], clip["limitMS"])
        issue[2] = frame(3.51)
        clip = runner.scanner_transition(launch + camera + issue + [form, frame(5, lower=70), frame(6)])
        self.assertEqual(clip["blankMS"], 10)
        for incomplete in ([], camera, issue + [form], camera + [form], launch + camera + issue):
            with self.assertRaises(ValueError):
                runner.scanner_transition(incomplete)

    def test_recording_is_scoped_to_the_simulator_and_stopped_after_failure(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(runner.subprocess, "Popen") as popen:
            with self.assertRaises(ValueError), runner.record_transition(None, Path(folder)):
                self.fail("Cannot start a recording for a native profile")
            popen.assert_not_called()
            with self.assertRaisesRegex(RuntimeError, "test failed"):
                with runner.record_transition("temp-device", Path(folder)):
                    raise RuntimeError("test failed")
            self.assertEqual(popen.call_args.args[0][:5], ["xcrun", "simctl", "io", "temp-device", "recordVideo"])
            process = popen.return_value.__enter__.return_value
            process.send_signal.assert_called_once_with(runner.signal.SIGINT)
            process.wait.assert_called_once()

    def test_gallery_keeps_only_named_snapshots_from_passing_simulator_tests(self):
        def export(*args):
            folder = args[-1]
            self.assertEqual(args[:3], ("xcresulttool", "export", "attachments"))
            names = ["Review-Before", "Review-After", "App Screenshot", "Review-Unsafe"]
            filenames = ["B.png", "A.png", "C.png", "../outside.png"]
            shots = [{"suggestedHumanReadableName": name + "_0_some-id.png",
                      "exportedFileName": filename, "timestamp": timestamp}
                     for timestamp, (name, filename) in enumerate(zip(names, filenames))]
            for name in filenames[:2]:
                (folder / name).write_bytes(name.encode())
            manifest = [{"testIdentifier": test, "attachments": list(reversed(shots))}
                        for test in ("A/testExample()", "A/testFailed()")]
            (folder / "manifest.json").write_text(json.dumps(manifest))

        with tempfile.TemporaryDirectory() as directory, patch.object(runner, "xcrun", side_effect=export) as call:
            root = Path(directory)
            passed = {"A/testExample"}
            self.assertEqual(runner.simulator_images(root / "mac.xcresult", "mac", passed), [])
            call.assert_not_called()
            images = runner.simulator_images(root / "phone.xcresult", "phone", passed)
            self.assertEqual([shot["title"] for shot in images], ["Before", "After"])
            self.assertEqual([(root / shot["path"]).read_bytes() for shot in images], [b"B.png", b"A.png"])

    def test_offline_report_keeps_failure_text_inside_the_data_block(self):
        error = "Unexpected </script><script>1</script>"
        with tempfile.TemporaryDirectory() as folder:
            summary = {"failures": [error]}
            runner.write_report(Path(folder), summary, {"copy": ["A/testX"]})
            html = (Path(folder) / "report.html").read_text()
            self.assertNotIn(error, html)
            data = html.split('<script id="data" type="application/json">')[1].split('</script>')[0]
            self.assertEqual(json.loads(data), {"summary": summary, "controls": {"copy": ["A/testX"]}})

    def test_offline_report_includes_missed_view_lines_without_source_code(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            info = {"hit": 10, "executable": 12, "missed": [5, 6]}
            (root / "coverage.json").write_text(json.dumps({
                "open2fa/Views/Codes/List.swift": info,
                "open2fa/ViewsOther/NotAView.swift": info,
                "open2fa/Services/Storage.swift": info
            }))
            runner.write_report(root, {}, {})
            html = (root / "report.html").read_text()
            data = html.split('<script id="data" type="application/json">')[1].split('</script>')[0]
            self.assertEqual(json.loads(data)["views"], {"Codes/List.swift": info})

    def test_discovery_rejects_disabled_or_empty_plans(self):
        test = {"identifier": "open2faUITests/Example/testOne()"}
        helper = {"identifier": "open2faUITests/VaultUITestCase"}
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "tests.json"
            for enabled, disabled, errors in [([helper], [], []), ([test], [test], []), ([test], [], ["error"])]:
                path.write_text(json.dumps({"values": [{"enabledTests": enabled, "disabledTests": disabled}],
                                            "errors": errors}))
                with self.assertRaises(RuntimeError):
                    runner.discover(path)
            path.write_text(json.dumps({"values": [{"enabledTests": [test, helper]}]}))
            self.assertEqual(runner.discover(path), {"Example/testOne"})

    def test_discovery_catches_a_suite_missing_from_the_build(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(runner, "ROOT", Path(folder)):
            tests = Path(folder) / runner.SCHEME
            tests.mkdir()
            (tests / "PhoneUITests.swift").write_text("#if !targetEnvironment(macCatalyst)\nfunc testAdd() throws {}\n#endif")
            (tests / "FilesUITests.swift").write_text("#if targetEnvironment(simulator)\nfunc testPick() async {}\n#endif")
            (tests / "MacUITests.swift").write_text("#if targetEnvironment(macCatalyst)\nfunc testMenu() {}\n#endif")
            self.assertEqual(runner.source_tests("mac"), {"MacUITests/testMenu"})
            plan = Path(folder) / "tests.json"
            found = {"identifier": "open2faUITests/PhoneUITests/testAdd()"}
            plan.write_text(json.dumps({"values": [{"enabledTests": [found]}]}))
            with self.assertRaisesRegex(RuntimeError, "FilesUITests/testPick"):
                runner.discover(plan, "ios")

    def test_every_expected_case_must_pass_on_each_device(self):
        def verify(rows):
            children = [{"nodeType": "Test Case", "nodeIdentifier": f"{name}()", "result": result}
                        for name, result in rows]
            report = {"testNodes": [{"nodeType": "Test Plan", "children": children}]}
            with patch.object(runner, "xcrun", return_value=json.dumps(report)):
                return runner.verify("example.xcresult", {"A/testX", "B/testY"})

        valid = [("A/testX", "Passed"), ("B/testY", "Passed")]
        self.assertEqual(verify(valid), ({"A/testX", "B/testY"}, []))
        for rows in [[], valid[:1], valid[:1] + [("B/testY", "Skipped")],
                     valid + [("B/testY", "Failed")], valid + [("C/testZ", "Passed")]]:
            with self.subTest(rows=rows):
                self.assertTrue(verify(rows)[1])

    def test_simulator_failure_reports_first_assertion_without_desktop_or_hierarchy(self):
        test = "Example/testOne"
        report = {"testNodes": [
            {"nodeType": "Test Case", "nodeIdentifier": test + "()", "result": "Failed", "children": [
                {"nodeType": "Failure Message", "name": "Button was hidden\nFull hierarchy",
                 "sourceLocation": {"filePath": "/dev/example/Example.swift", "lineNumber": 19}}
            ]}
        ]}
        with patch.object(runner, "xcrun", return_value=json.dumps(report)):
            self.assertEqual(runner.verify("phone.xcresult", {test}),
                             (set(), [test + " Failed · Example.swift:19 · Button was hidden"]))
            self.assertEqual(runner.verify("mac.xcresult", {test}), (set(), [test + " Failed"]))

    def test_line_union_and_uncovered_views(self):
        def line(number, count):
            return {"line": number, "isExecutable": True, "executionCount": count}

        with tempfile.TemporaryDirectory() as folder, contextlib.redirect_stdout(io.StringIO()):
            root = Path(folder).resolve()
            source = root / "open2fa/Views/Example.swift"
            source.parent.mkdir(parents=True)
            source.touch()
            bodies = {f"Example:{i}": (source, i) for i in (1, 2)}
            phone = json.dumps({str(source): [line(1, 4), line(1, 0), line(2, 0)]})
            pad = json.dumps({str(source): [line(1, 0), line(2, 1)]})
            with patch.object(runner, "ROOT", root), patch.object(runner, "xcrun", side_effect=[phone, pad, phone]):
                inventory = runner.UIInventory(bodies, {"Example:2": (source, 2)}, {"add"}, set())
                metrics, errors = runner.coverage(["phone", "pad"], root, True, inventory)
                self.assertEqual(errors, [])
                self.assertEqual(metrics["View lines"], {"executable": 2, "hit": 2})
                metrics, errors = runner.coverage(["phone"], root, True, inventory._replace(unused={"add"}))
                self.assertEqual(metrics["swiftuiBodies"]["missed"], ["Example:2"])
                self.assertEqual(metrics["renderMethods"]["missed"], ["Example:2"])
                self.assertEqual(len(errors), 3)
                self.assertTrue(any("A11y.add" in failure for failure in errors))

    def test_inventory_separates_views_modifiers_styles_and_shapes_in_one_file(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(runner, "ROOT", Path(folder)):
            design = Path(folder) / "open2fa/DesignSystem"
            design.mkdir(parents=True)
            (design / "AccessibilityID.swift").write_text('static let submit = "submit"')
            (design / "Example.swift").write_text("""
                var body: some View { Text("First") }
                @MainActor private var body: some SwiftUI.View { Text("Second") }
                func body(content: Content) -> some View { content }
                func makeBody(configuration: Configuration) -> some View { configuration.label }
                func path(in rect: CGRect) -> Path { Path() }
                // var body: some View { EmptyView() }
                var body: String { "Other" }
            """)
            inventory = runner.ui_inventory()
            self.assertEqual(len(inventory.bodies), 2)
            self.assertEqual(len(inventory.render_methods), 3)
            self.assertEqual(inventory.unused, {"submit"})

    def test_control_lookups_use_only_active_queries_in_passing_cases(self):
        source = r'''
            static let all = "filter.all"
            static func tag(_ name: String) -> String { "filter.\(name)" }
            static let period = "add.period"
            static let forgotten = "button.missing"
            static let conflictPrefix = "conflict."
        '''
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "phone.log"
            path.write_text("""
Test Case '-[open2faUITests.A testPassed]' started.
    t =    0.21s   Find the "filter.all" Button
    t =    1.99s Tap "add.period-Increment" Button
    t =    2.45s   Find the "conflict.1" Button
    t =    2.55s Checking existence of `"button.missing" Button`
Test Case '-[open2faUITests.A testPassed]' passed (3 seconds).
Test Case '-[open2faUITests.A testFailed]' started.
    t =    0.10s Find the "filter.Work" Button
    t =    0.50s Tap "button.missing" Button
""")
            passed = ["A/testPassed"]
            queries = runner.identifier_lookups(source, [(path, set(passed))])
            self.assertEqual(queries, {"all": passed, "period": passed, "tag": [],
                                       "forgotten": [], "conflictPrefix": passed})
            all_queries = runner.identifier_lookups(source, [(path, {"A/testPassed", "A/testFailed"})])
            self.assertEqual(all_queries["tag"], ["A/testFailed"])

    def test_failure_removes_only_the_disposable_simulator(self):
        with patch.object(runner, "xcrun", side_effect=["new-id", "", "", "", ""]) as xcrun, \
                patch.object(runner.subprocess, "run") as run, contextlib.redirect_stdout(io.StringIO()):
            with self.assertRaisesRegex(RuntimeError, "test failed"):
                with runner.simulator("phone", "iPhone", "iOS") as device:
                    self.assertEqual(device, "new-id")
                    raise RuntimeError("test failed")
            run.assert_called_once_with(["xcrun", "simctl", "shutdown", "new-id"],
                                        stderr=runner.subprocess.DEVNULL, timeout=120)
            self.assertEqual(xcrun.call_args_list[3].args[:3], ("simctl", "addmedia", "new-id"))
            self.assertEqual([p.name for p in xcrun.call_args_list[3].args[3:]],
                             ["Open2FA-Sample.png", "Open2FA-NoQR.png"])
            self.assertEqual(xcrun.call_args.args, ("simctl", "delete", "new-id"))

    def test_timeout_during_simulator_setup_or_shutdown_still_attempts_deletion(self):
        for step in ["bootstatus", "addmedia", "shutdown"]:
            def command(args, **options):
                if args[1] == "simctl" and args[2] == step:
                    self.assertGreater(options["timeout"], 0)
                    raise runner.subprocess.TimeoutExpired(args, options["timeout"])
                return "new-id" if args[2] == "create" else ""

            with self.subTest(step=step), contextlib.redirect_stdout(io.StringIO()), \
                    patch.object(runner.subprocess, "check_output", side_effect=command) as output, \
                    patch.object(runner.subprocess, "run", side_effect=command):
                with self.assertRaises(runner.subprocess.TimeoutExpired):
                    with runner.simulator("phone", "iPhone", "iOS"):
                        self.assertEqual(step, "shutdown")
                self.assertEqual(output.call_args.args[0], ["xcrun", "simctl", "delete", "new-id"])


if __name__ == "__main__":
    unittest.main()

# Open2FA UI regression tests

From the repository root on a Mac with Xcode 26 or newer, Python 3.9+ and an iOS Simulator runtime, run

```sh
./scripts/test-ui.py
```

For a quick check between edits, run

```sh
./scripts/test-ui.py --only smoke
```

This runs ten scenarios on a single large iPhone, including the scanner video, account creation, a cold relaunch, password changes, transfer by QR, simulated cloud restore, Photos, search, copying, pinning, deletion and timer movement. The result is marked as a partial run. Use the full command before merging to verify every test and enforce UI coverage.

The runner uses the latest installed runtime that supports the device set. It creates a new simulator of each selected size and deletes only the devices it created. It builds once per platform and runs test cases serially. The default Xcode is /Applications/Xcode.app when present. Override it with `DEVELOPER_DIR` when needed. For example, to reproduce an older runtime with a newer toolchain, run

```sh
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./scripts/test-ui.py --runtime 26.5
```

The simulator workflow also runs in CI. For a focused local run, use `--only phone`, `--only small`, `--only ipad` or `--only motion`. For one method in Xcode select the shared `open2faUITests` scheme and its matching device. The `open2fa` scheme runs the hosted unit tests separately. When using an existing simulator, disconnect its hardware keyboard so software-keyboard and secure-entry assertions can run. Choose a test-only device. Copy and Files tests write sample data on that device.

The runner adds two images to the new large iPhone before testing. One holds a synthetic QR code and the other has three colored bands and no code. For a manual Xcode run of `PhotoPickerUITests`, set `TEST_SIMULATOR` to the UDID of a booted, disposable iPhone and add these as the two newest images first.

```sh
xcrun swift scripts/photo-fixture.swift "$TMPDIR/Open2FA-Sample.png" "$TMPDIR/Open2FA-NoQR.png"
xcrun simctl addmedia "$TEST_SIMULATOR" "$TMPDIR/Open2FA-Sample.png" "$TMPDIR/Open2FA-NoQR.png"
```

## What runs

| Profile | Scenarios |
| --- | --- |
| Smoke, optional | The motion check and nine selected iPhone tests, all also run in the full matrix |
| Large iPhone | All iOS cases outside `WorkspaceUITests`, including rotation to regular width |
| iPhone SE (3rd generation) | All `LayoutUITests` and `DesktopLayoutUITests` plus selected onboarding, migration, cloud, slow unlock, account and encrypted restore flows with the compact keyboard viewport |
| iPad | `WorkspaceUITests`, both card layouts, slow unlock, unreadable records, filter reset, large vault search and copying selected search text |
| Motion | One scanner-to-confirmation run with a video check for a blank sheet, before the rest of the large iPhone tests |
| iPhone Duo, optional | Compact display with a system side strip, including Back, backgrounding, the software keyboard, search and large text |
| Mac Catalyst, optional | Native sidebar, inspector, menu shortcuts, adding an account, preferences, manual lock and explicit authentication |

The test classes cover these paths.

- `ScenariosUITests`, `AccessUITests` and `MoreUITests` exercise setup, migration, unlock failures, biometrics, recovery, timeout, password changes, settings, banners, export through Files, 2FAS import, masking, copying, search and row actions.
- `AddAccountUITests` and `EditingUITests` exercise QR and clipboard entry, validation, OTP parameters, counters, tags, pinning, icons, cancellation and deletion. `PhotoPickerUITests` verifies the rendered thumbnail before selecting it in the system picker, including the fallback when camera access is denied and a retry after choosing an image without a QR code. The tests also interrupt a slow transfer, pick a different image, and check that an unreadable photo leaves both manual entry and the camera usable.
- `PersistenceUITests` terminates the app and reopens its own encrypted SwiftData database. It checks the HOTP counter, masking, and old and new passwords after a cold launch. A write failure just before the transaction commits exercises add, edit, pin, counter advance, deletion, first restore and merge. The tests check that the user can retry and that a relaunch shows exactly the expected accounts. The new-vault case also runs on SE and on Duo when requested.
- `ClipboardUITests` uses the real iOS edit menu. It pastes the unformatted value, then checks that Paste disappears when a 15-second TOTP changes, after 30 seconds for an HOTP, and after 60 seconds for a copied secret. These checks and the 45-second transfer timeout use real elapsed time.
- `DocumentUITests` exports synthetic files into On My iPhone, selects them with the system picker and verifies the merged records in the vault. Cases cover Aegis, Raivo, andOTP, Bitwarden, lists of OTP links, generic JSON, unsupported encrypted files and input with no usable records.
- On the large iPhone, SE and iPad, the large vault test filters 120 accounts by name and tag. It advances the last HOTP above the keyboard and checks both that account and the neighboring counter after switching filters.
- `DesktopLayoutUITests` exercises the desktop SwiftUI branch on narrow simulators. It tests login and form focus, the collapsed sidebar, counter actions and importing a QR image from Files. This covers the shared code, with iOS providing the file picker and keyboard.
- `CloudUITests` and `TransferUITests` exercise cloud retries, interrupted replacement and deletion, lost confirmation of a password change, conflict resolution, restore, merge, Google migration, encrypted documents, reauthentication and transfer expiry. The transfer round trip reads the QR from the screen and checks the counter in a fresh vault. A conflicting backup fixture contains divergent copies of the same ID alongside a valid account.
- `LayoutUITests` exercises large text, dark appearance, English and Russian, keyboard avoidance, Reduce Motion, Reduce Transparency, live code changes, countdown geometry and copy feedback. Tests compare row positions during previews at both XXXL and the largest accessibility size, check search after returning from Settings and rotate the scanner with the largest text. Pixel checks inside service badges catch empty placeholders when imported SF Symbols are unavailable on the device. With Reduce Transparency, pixel samples on both sides of each glyph must match the opaque header and dock surfaces in both appearances. Accessibility audits check traits, descriptions, hit regions, clipping and contrast on the list, settings and timeout screens. Additional audits cover onboarding, restore, password creation, add methods, manual entry, account details and editing.
- `WorkspaceUITests` and `CatalystUITests` cover split layouts, card selection, the inspector, keyboard input and the large-text shortcut menu. The desktop layout on iPad exercises SwiftUI rendering, including card stability during preview and copy. Native Mac events are covered by the Mac profile. On a landscape iPhone, the shortcuts menu must stay above the first card. Tests rotate an open form, save or cancel it and check the selected inspector. On iPad, shortcuts from search must retain the query. A second command inside an open draft must preserve its contents and must never queue another sheet. Settings must prevent commands from switching the list filter, opening an inspector or focusing search underneath. On iPhone the insertion point must remain in the open form. Explicit lock stays available from a draft. The settings shortcut is `⌥⌘,` on iOS and iPadOS and `⌘,` on Mac. In search, `⌘C` copies selected text. Outside the field, it copies the selected card or the only matching code. The iPad test advances a selected HOTP and pastes the new value after filtering out that card to catch stale or unrelated copies.

Additional regression checks cover these situations.

- A legacy vault upgrades with a known HOTP value. An unreadable record must leave the vault locked and explain the failed migration. A legacy cloud restore must reject a wrong password and only prompt for the upgrade once.
- A simulated camera failure after the flashlight was switched on must offer a retry. The next scan starts with the flashlight off and adds the account exactly once.
- A test frame simulates a bright display beside a dark surface. Tests sample the actual white and black halves inside the viewfinder, compare the guide with its border, and check the rendered contrast of the instructions and controls. The instruction must have a uniform background with Reduce Transparency on or off. At the default text size, both bottom controls must align on one row with equal heights.
- Tapping above the single-line input must focus the correct field in manual entry, confirmation and editing. A tag has its own removal target of at least 44 × 44 points. At standard text size the manual entry, confirmation and collapsed editor actions must fit on iPhone SE without scrolling.
- At the end of the account list, copying must keep the entire last row above the message and preserve its position until the message disappears. The largest-text cases wait for two identical message frames fully inside the window before comparing the bounds. Both phones exercise swipe actions and copying with standard text. Both phones and the iPad also exercise copying in Russian at the largest accessibility size. On iPad the inline confirmation must have room for the full localized word. A separate iPhone test copies from search with the keyboard open and checks that the result, confirmation and original query stay visible.
- At the maximum 300-second period, the header must fit the title, a three-digit timer and Settings on iPhone SE. The test copies partway through a second, waits for the next tick and compares the toolbar and clipboard countdowns in one accessibility snapshot. It also checks the rendered width of the Russian confirmation at the largest text size.
- The list, settings and timeout screens run the native Dynamic Type audit. The list audit waits for four seconds remaining in a five-second cycle so that both codes are visible and the digit transition has finished. Other tests measure the rollover with animations enabled. iOS limits scaling for standard navigation buttons. For forms, tests compare rendered code sizes at the default and largest text settings, check that the digits fit, and verify actions at the largest size. The full-screen audits include element detection.
- A cloud vault changes while its password is being entered, records exist without a readable header, or a connection drops during a confirmed deletion. Choosing a cloud name must keep the larger local HOTP counter. A repair must stop if the remote record becomes unreadable. A truncated cloud record must leave the local counter and the conflict intact.
- A pending cloud replacement or deletion blocks password changes with an explanation. After resuming, the password form must open again. If a competing revision wins during a password change, the proposed password must fail on the next unlock. If the server committed the change but its response was lost, the new password must work and the old one must fail.
- An explicit retry after a failed Touch ID prompt must open the expected vault. Manual lock with a draft open must wait for an explicit sign-in.
- Rotating the phone must preserve account edits, a pasted key and the password-change form. The large phone switches between the regular workspace and compact navigation in both directions. The active field must stay between the navigation bar and keyboard on successive observations. After rotating an inspector edit, the test types again without touching the field. Cancelling in landscape must restore the same selection. Each rotation test restores portrait orientation on teardown.
- Native accessibility audits also check backup, import, password change, scanner fallback, confirmation, unlock, reauthentication, QR transfer and cloud recovery. Large-text cases check the distance between recovery actions and whether the first code clears the search bar on iPhone SE.
- Switching between mixed periods and a single countdown must keep the header controls aligned. After a password change interrupted by a lost network response, the Settings target must still line up with the right edge of Add and stay clear of the timer.

## Optional iPhone Duo tests

Use `./scripts/test-ui.py --only duo` with an installed simulator runtime that lists iPhone Duo. It has a separate runtime even when its iOS version matches the standard simulators. This profile exercises the initially active compact display. On multi-display simulators the tests switch to the Settings app to send Open2FA to the background, check its process state and return. They make no changes in Settings. Physical display switching still needs a device check.

## Scanner animation

The full command includes the motion profile. Run just this check with `./scripts/test-ui.py --only motion`. It records the disposable simulator with `simctl` during the test, with no microphone or host desktop capture. Open the scanner transition in `report.html` or inspect the full `scanner.mp4`.

The test verifies the account and expanded form. A second check uses AVFoundation to sample 200 points in every frame from the simulated black viewfinder to the white confirmation cards and dark Add button. It fails if the transition is missing or if at least 68 of the 70 points in the bottom 35% stay white for 80 ms. This catches the white flash that used to occur while the sheet expanded. The threshold is specific to the default light theme, portrait orientation and a large iPhone. Check the video when changing that design. The check does not measure overall frame pacing.

## Native Mac tests

```sh
./scripts/test-ui.py --include-mac
./scripts/test-ui.py --only mac
```

The first command runs Mac Catalyst before the full simulator matrix. The second runs only Catalyst. Both take over the foreground window, keyboard and pointer during the Mac cases. Use a private, unlocked desktop and stop screen recording or sharing first. The app hides the vault during capture. Allow macOS UI testing if prompted. XCTest needs a local Apple Development identity for the project's team, overridable with `OPEN2FA_MAC_TEAM`. The test build has its own bundle identifier and omits the live iCloud and App Group entitlements.

## Pass criteria and diagnostics

The runner checks free space before creating each simulator and every two seconds while Xcode is running, even if the test log goes silent. Below 1 GiB on the results or home volume it stops its own build, closes its disposable simulator and exits with an error. This reserve helps with cleanup. Allow several additional gigabytes for the build, simulator and coverage data. A run interrupted for space does not count as a pass.

The command exits nonzero for a failed build or test run and for disabled, missing, skipped or failed tests. Xcode discovers the method list. The runner cross-checks discovery against the existing source convention of one class per `*UITests.swift` file with the same name and a file-level platform guard. This catches a suite accidentally dropped from the target. A repeated case must pass on every selected profile. Partial runs check only the selected profiles.

For each simulator profile the runner checks the XCTest log for animation timeouts and queries the disposable simulator for UIKit presentation conflicts from `open2fa`. A second sheet can fail to appear even when later assertions pass. A Debug-only event also catches a transient “Account not found” screen when closing the editor or detail. It records no account data. On iPhone the deletion tests wait for a stationary Add button, open the menu and return to the empty list. On iPad they remove the selected account from the inspector, the editor and the card menu. They check that the inspector closes, the other account stays available and reopening an empty inspector shows its prompt. The report lists the active test and time for each presentation issue. The Mac system log is never inspected.

The full run also checks UI coverage.

- Xcode must report a hit on the declaration line of each `var body: some View` under `open2fa`, including the privacy cover and reusable components. The runner discovers declarations in the project's current single-line Swift style.
- Drawing methods are measured separately. Each view modifier's `body(content:)`, button style's `makeBody(configuration:)` and custom shape's `path(in:)` must execute.
- Every Swift file under `open2fa/Views` must have executed code.
- The test sources must reference every shared `AccessibilityID` member. This static check catches forgotten identifiers. It cannot tell whether a particular control was visible or tapped.
- Each ID also needs a recorded XCTest lookup or interaction from a passing case. The runner parses the `Find the`, `Tap`, `Press` and `Swipe` activity lines in the Xcode logs. It recognizes stepper buttons and groups dynamic IDs by their factory, so one tag covers the tag ID family. An existence check alone does not count. See `controls.json` for the reverse index from ID to tests. If an Xcode update changes activity formatting, inspect the raw logs before updating the parser.

Each invocation prints its unique directory under `.build/ui-results/`. Open `report.html` in a browser to compare device results, search by test or shared control name and expand test rows to see which controls they resolved. The report works offline. Open the relevant `.xcresult` in Xcode to inspect the failed step, UI hierarchy and screenshots. Treat Mac attachments as private because they can include desktop and system menu contents.

The gallery shows only named `capture()` screenshots from passing simulator tests. Search by test name, device or screen. Try `BeforePreview` or `Scanner`. Keep the `screenshots` folder next to the report. Mac screenshots and automatic XCTest diagnostics stay in the result bundle.

For each failed simulator case the report shows the first line of the XCTest failure message and the source file and line when available. Mac failure details stay in the local test artifacts.

The runner also saves build and execution logs, the enumerated tests, `summary.json` and `coverage.json`. The latter merges executable source lines across devices and lists missed line numbers per file. A hit in a view file only establishes that code from that file ran. It does not prove that every state was reached or that every animation frame is correct.

The runner uses `.build/ui-derived-data` by default. After successful verification it deletes only temporary `.profraw` counters in the merged profiles of the simulators it created. Archives, merged profiles, failed runs and custom build directories are preserved. Override the build directory with `OPEN2FA_DERIVED_DATA` or reuse an existing SwiftPM package cache with `OPEN2FA_PACKAGES`. Build products and test reports are ignored by Git.

Expand “Line coverage by view file” in the report to see the number of lines executed in each file under open2fa/Views. Check the filter to focus on files with missed lines. Line numbers refer to the revision under test.

## Test boundaries

Debug launches with `-uiTesting` normally use a fresh in-memory vault, isolated preferences, synthetic accounts, stub biometrics, simulated camera authorization and an in-memory cloud gateway. An injected QR image goes through the real encoder and decoder. Incoming documents use the real encrypted backup codec. The app never reads the host clipboard for test imports. Mac test copies also use an isolated pasteboard. Use synthetic secrets only.

The scanner contrast fixture sets `UITEST_CAMERA=splitExposure` in the simulator. The app supplies only the bright and dark preview, leaving the overlay and buttons unchanged. The system Photos tests choose a real thumbnail. `UITEST_PHOTO_READ` can delay or fail the transfer after selection. These flags require a Debug build and `-uiTesting`.

With `-uiSlowAccountReads` the test repository holds each decrypted result for six seconds before publishing it. Tests check one accessibility snapshot for the real loading indicator, its localized label and the absence of the account, add, backup and empty states. They also cover returning within the lock timeout, going to the background with an immediate lock, and the empty result at the largest Russian text size. The empty card must keep the entire Add button above the search bar and open the add menu. At the same text size both biometric retry and password fallback must fit without scrolling.

Only `PersistenceUITests` reuses a temporary database. The `-uiDiskVault` argument accepts a UUID. The app builds its own temporary file paths, including a separate legacy Realm path, and reuses a matching preferences suite. The Keychain and cloud stay in memory. With `-uiFailFirstWrite` the first account transaction throws a simulated out-of-space error. No disk is filled.

Animations normally run. Only the long-press context-menu cases use `-uiStaticMenus` because XCTest on iOS 26.5 and 27.2 can wait indefinitely for that system animation. Layout checks assert visible state, geometry and transitions. They cannot certify frame pacing. The screen capture test forces the privacy shield on a returning simulator. Actual screen capture always takes precedence.

On iOS 26.5 and 27.2, the contrast audit can flag even a white navigation title on a near-black surface. For specific labels, section headings in the confirmation form, countdowns, toolbar buttons, the expiring test code and the three manual OTP types, [RenderedContrast.swift](Support/RenderedContrast.swift) checks the labeled region of the screenshot and requires a measured sRGB luminance ratio of at least 4.5:1. For the two revealed onboarding password fields and the manual Base32 input, a clipping warning requires an exact value match, room for the text at the audit font size and the same ratio. The tests check interactions at compact sheet scale, expand for text metrics and dismiss the keyboard to avoid sampling covered fields. Other findings fail the audit. Screenshots are diagnostic attachments with no pixel-perfect baseline.

Before release, also check real camera focus and permissions, the Photos picker, biometric hardware, VoiceOver, clipboard expiration, capture protection and two-client iCloud synchronization. Check window resizing, hover, Return outside a text field and Escape with a physical keyboard. XCTest on the available simulators did not deliver the latter two events to the window. See the [device test protocol](../docs/review-2026-12-12/TEST_RUNS.md).


# <img src="https://github.com/AginSquash/open2fa/blob/master/open2fa_logo.png?raw=true" alt="Logo" width="40" height="40">  Open2FA

### Two-factor authentication app for iOS and macOS

[![Latest Release](https://img.shields.io/github/v/release/AginSquash/open2fa)](https://github.com/AginSquash/open2fa/releases)
![Platform](https://img.shields.io/badge/iOS-17.0%2B-orange)
![Platform](https://img.shields.io/badge/macOS-14.0%2B-orange)

Open2FA is a simple, open source two-factor authentication application written using SwiftUI. Two-step verification helps you protect your accounts, even if attackers have your password.

- All your codes are stored encrypted (AES-256) 🔐.
- Codes can be added via QR scan or manually 📷
- FaceID and TouchID support 👨‍🦱
- Import and export encrypted file with codes 📲
- Keep your vault on one device or enable encrypted sync through your private iCloud account.
- Copy a code with Shortcuts using the account ID shown in the editor. The action requires biometric authentication.

This branch targets iOS 17 and Mac Catalyst 17 (macOS Sonoma 14). It includes TOTP, HOTP and Steam Guard. Widget and AutoFill extensions are unavailable in this build.

[<img src="screenshots/appstore-badge.png" height="50">](https://apps.apple.com/app/open2fa/id6497407368)

### Screenshots
<img src="https://github.com/AginSquash/open2fa/blob/master/screenshots/screenshot1_0.95.png?raw=true" width="250" alt="Screenshot of the Login screen" /> &nbsp;
<img src="https://github.com/AginSquash/open2fa/blob/master/screenshots/screenshot2_1.2.1.png?raw=true" width="250" alt="Screenshot of the token list" /> &nbsp;
<img src="https://github.com/AginSquash/open2fa/blob/master/screenshots/screenshot6_0.95.png?raw=true" width="250" alt="Screenshot of the edit list" />

<img src="https://github.com/AginSquash/open2fa/blob/master/screenshots/screenshot_mac.png?raw=true" width="350" alt="Screenshot of the macOS version" /> 


## Getting Started
 1. Download the latest version of the source code
 > git clone https://github.com/AginSquash/open2fa.git
 2. Go to **open2fa** folder and open the **open2fa.xcodeproj** file.
 3. Wait until xcode downloads all dependencies and then run project.  

## Localization

The generated Swift files are checked in, so a normal build works without SwiftGen.
Use `L10n.Common.cancel` or `L10n.Backup.row(42, message)` in the app and
`CoreL10n.Otp.invalidParameter(name)` in Open2FACore. Pass the resulting string directly
to SwiftUI. The compiler checks the member and argument types. The bundle chooses
the translation at runtime.

1. Edit the same key in both `en.lproj` and `ru.lproj` under [open2fa/Locale](open2fa/Locale)
   or [Open2FACore resources](Packages/Open2FACore/Sources/Open2FACore/Resources).
   Use stable names such as `backup.row` and one entry per line. English defines
   the generated API and fallback text. Keep format arguments in the same order.
2. Install SwiftGen with `brew install swiftgen` (tested with 6.6.3). Run these commands
   from the repository root and include the updated `*.generated.swift` files in your change.

   ```sh
   swiftgen config run
   python3 scripts/check-localizations.py
   ```

Xcode checks for missing, empty and duplicate translations and mismatched format
arguments. When SwiftGen is installed, it also compares a fresh generation with the
checked-in files. CI always runs both checks. Register new tables and languages in
[scripts/localization-inputs.xcfilelist](scripts/localization-inputs.xcfilelist).

The system reads permission prompts from `InfoPlist.strings`. Keep Siri phrases in
`AppShortcuts.strings` with the `${applicationName}` token. SwiftGen emits the literal
initializers required by Xcode's App Intents extractor from those phrases and the
`intent.*` keys. The intent's behavior stays in [CopyCodeIntent.swift](open2fa/App/CopyCodeIntent.swift).

## UI tests

Run `./scripts/test-ui.py` from the repository root to test on fresh iPhone, iPhone SE and iPad simulators. For a quick check during development, `./scripts/test-ui.py --only smoke` runs ten scenarios on one iPhone. The full command enforces coverage and also runs in CI.

Use `--include-mac` to also automate the foreground Mac Catalyst app. A separate `--only duo` run checks the compact iPhone Duo display when its simulator runtime is installed. See [UI testing](open2faUITests/README.md) for requirements, coverage and results.

## TestFlight

Both lanes use `/Applications/Xcode.app` without changing the system-wide Xcode selection.
Run `bundle update fastlane` to update the tool and commit the resulting `Gemfile.lock`.
Bundler defaults to the same Xcode for compiling native gems unless you set `DEVELOPER_DIR`.

Run `bundle install` from the repository root. For a new setup, copy
[`fastlane/.env.example`](fastlane/.env.example) to `fastlane/.env` and set your App Store
Connect team key ID, issuer ID and path to the private `.p8` file. Keep `.env` and
`.p8` files out of Git. Fastlane uses this key for TestFlight uploads.

For signing, Xcode needs an Apple Distribution identity and a matching iOS App
Store profile for `com.vladvrublevsky.open2fa` on team `Z7788V56C7`. If export
reports `No Accounts` or `No profiles` even though the team appears in **Xcode →
Settings → Apple Accounts**, use the signed-in Xcode app to obtain the profile.
In **Window → Organizer → Archives**, select the Open2FA archive and choose
**Distribute App → Custom → App Store Connect → Export**. Keep the existing
build number and choose **Automatically manage signing**. Once the review screen
shows the App Store profile, retry `beta` or finish exporting locally and use
`upload_only` with that IPA. A failed export may leave an older IPA on disk.

Run `bundle exec fastlane beta` to archive the iOS Release build and export
`open2fa.ipa`. Fastlane checks the bundle ID, encryption flag, version and build
number, then commits the timestamp build number (`YYMMDDHHmm`) and creates a
local `v<version>-<build>` tag before uploading to TestFlight. It does not push
to Git. Commit any changes to `open2fa.xcodeproj/project.pbxproj` first.

To retry an upload without rebuilding or changing Git, run
`bundle exec fastlane upload_only`. It uses `open2fa.ipa` in the repository root.
Use `bundle exec fastlane upload_only ipa:path/to/build.ipa` for another file.

## Support
Need help with the app? Feel free to contact me via: <br>
Email: <vladislav.vrublevsky@gmail.com> <br>
Telegram: http://t.me/aginsquash

## Notes
This product includes software developed by the "Marcin Krzyzanowski" (http://krzyzanowskim.com/). <br>
I'd also like to thank all the library developers and of course the wonderful SwiftUI community.


## License

Copyright (C) 2024 Vladislav Vrublevsky <vladislav.vrublevsky@gmail.com>

This software is provided 'as-is', without any express or implied warranty.

In no event will the authors be held liable for any damages arising from the use of this software.

Permission is granted to anyone to use this software for any purpose,including commercial applications, and to alter it and redistribute it freely, subject to the following restrictions:

- The origin of this software must not be misrepresented; you must not claim that you wrote the original software. If you use this software in a product, an acknowledgment in the product documentation is required.
- Altered source versions must be plainly marked as such, and must not be misrepresented as being the original software.
- This notice may not be removed or altered from any source or binary distribution.
- Redistributions of any form whatsoever must retain the following acknowledgment: 'This product includes software developed by the "Vladislav Vrublevsky" (AginSquash).'

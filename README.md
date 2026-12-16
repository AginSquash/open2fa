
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

## UI tests

Run `./scripts/test-ui.py` from the repository root to test on fresh iPhone, iPhone SE and iPad simulators. For a quick check during development, `./scripts/test-ui.py --only smoke` runs ten scenarios on one iPhone. The full command enforces coverage and also runs in CI.

Use `--include-mac` to also automate the foreground Mac Catalyst app. A separate `--only duo` run checks the compact iPhone Duo display when its simulator runtime is installed. See [UI testing](open2faUITests/README.md) for requirements, coverage and results.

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

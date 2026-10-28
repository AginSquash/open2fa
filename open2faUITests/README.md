# UI tests

Run the shared scheme `open2faUITests` on an iPhone simulator (iOS 18+). The `open2fa` scheme does not include these tests, and CI does not run them.

In the simulator, turn off **I/O → Keyboard → Connect Hardware Keyboard**. `typeText` into a `SecureField` is unreliable while a hardware keyboard is connected.

The app is launched with `-uiTesting`. That uses an in-memory vault, fake biometrics, and a fake iCloud account. A cloud-only header (no local vault) is wrapped with `correct horse battery`.

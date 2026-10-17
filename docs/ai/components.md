# Components

- `VaultService` — create/unlock/миграция v1→v2/смена пароля/заголовок в облаке/бэкап. `VaultSession` = DEK + legacy-ключ + заголовок.
- `VaultHeader` — формат заголовка (+ CKRecord, `VaultHeaderObject` в Realm).
- `CryptoService` — PBKDF2 (CommonCrypto), AES-GCM (CryptoKit; CryptoSwift только для v1), wrap/unwrap ключей, `constantTimeEqual`.
- `KDFParams` — параметры v1/legacy-файлов; `PasswordPolicy` — правила нового пароля.
- `KeychainService` — DEK под биометрией + материал v1; `inMemory` для тестов.
- `BiometricAuthService.authenticatedContext()` — `LAContext` после успешной биометрии, передаётся в Keychain.
- `StorageService` — Realm schemaVersion 2 (`cipherVersion`, `VaultHeaderObject`), `commitMigration`, wipe on delete.
- `CloudKitService` — private DB; `VaultHeader` (claim / push с `ifServerRecordUnchanged`), v1 `PublicEncryptData` только для чтения.
- `Core2FA_ViewModel` — сессия: DEK, аккаунты, таймер от часов, lock/wipe, экспорт бэкапа.
- `SessionController` / `RootView` — владелец сессии, переключение логин ↔ главный экран.
- `OTPAuthURL` — разбор/сборка `otpauth://` (digits/period/algorithm). `QRImageDecoder` — QR из картинки.
- `SensitivePasteboard` — `localOnly` + TTL.
- `SceneDelegate` — privacy shield (iOS: resign; Mac: background; запись экрана), минимальный размер окна на Mac.
- `AppDelegate.buildMenu` — ⌘N, ⌘F, ⌘L, ⌘, (уведомления `.addAccountRequested` и др.).
- `ChangePasswordView` — смена пароля (rewrap DEK).
- Тесты: `open2faTests` (vault, миграция, бэкап, OTP, QR).

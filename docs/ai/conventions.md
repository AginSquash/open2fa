# Conventions

- ViewModels и сервисы с UI-состоянием — `@MainActor`.
- PBKDF2 не на main: `CryptoService.deriveKey` считает в `Task.detached`.
- Новые пароли (создание и смена): минимум 12 символов, не меньше 4 разных символов, короткий denylist (`PasswordPolicy.evaluate(_:)` для живого чеклиста, `rejectionReason(_:)` для валидации). Импорт backup и unlock старого vault политику не применяют — иначе пользователь не восстановит данные.
- Локализация: ключ = английская строка в `Localizable.strings` (en + ru).
- Секреты, пароли, пути импорта не логировать. `_debugPrint` только в DEBUG.
- Keychain service `com.vladvrublevsky.open2fa.local`: только материал v1 (salt, IV, KVC, params) до миграции. Без iCloud Keychain (`synchronizable(false)`, `whenUnlockedThisDeviceOnly`).
- DEK только в `com.vladvrublevsky.open2fa.biometric` с `.biometryCurrentSet`. Fallback — пароль, не device passcode.
- `UserDefaults.alreadyInited` писать только после успешного создания vault.
- Нет заголовка и нет v1-материала, но есть `alreadyInited` или ciphertext в SwiftData (или неперенесённый Realm-файл) — не создавать новый vault (`needsRecovery`).
- Удаление аккаунта: tombstone в CloudKit, `account_data` и IV затираются. В SwiftData флаг называется `tombstone` (имя `isDeleted` SwiftData не сохранял).
- Не возвращать plaintext export. `O2FA_Unencrypted` удалён намеренно.
- Legacy MD5-AES (старый `.o2fa`) — только import, затем сразу re-encrypt текущей схемой.
- Крипто-логику vault держать в `VaultService`. Для тестов собирается `Dependencies.test()` (`KeychainService(inMemory: true)`, SwiftData в памяти).
- Новые поля `AccountData` — с значением по умолчанию и `decodeIfPresent`: записи шифруются и синхронизируются между версиями.
- Автофокус полей — `.autofocus(...)` (только Catalyst); `.defaultFocus` на iOS не срабатывает.
- Хост unit-тестов — само приложение: под XCTest `SceneDelegate` не поднимает UI (иначе CloudKit/Keychain без подписи падают).

## Тесты

- Фейки собираются в `Dependencies.make` (`InMemoryCloudGateway`, `StubBiometrics`, свой `UserDefaults`, временная `extensionFolder`). Хелпер — `makeTestDependencies` / `AppTestCase`.
- Ждать состояние через `waitUntil`. `Task.sleep` в тестах только внутри `waitUntil`.
- Тесты не пишут в `UserDefaults.standard`, реальный Keychain, CloudKit, App Group и `Documents/default.realm`.
- Идентификаторы доступности в `open2fa/DesignSystem/AccessibilityID.swift` должны оставаться синхронными с `open2faUITests/Support/A11y.swift`. Стеклянные поверхности оформлять исключительно через `CalmGlass.swift` (нативный Liquid Glass на iOS 26+, fallback на iOS 17–18, непрозрачная поверхность при `accessibilityReduceTransparency`).
- UI-тесты — схема `open2faUITests`, только локально. Запуск с `-uiTesting` (in-memory граф). В симуляторе выключить I/O → Keyboard → Connect Hardware Keyboard. Тумблер жать по правой кромке (координата ~0.92): внешняя ячейка Switch не переключает внутренний. `typeSecure` скроллит поле выше клавиатуры и тапает, пока в дереве нет `Keyboard Focused`.
- `UITestLaunch.applyStandardDefaults` пишет `-uiDefaults` до сида. Перед `vault.unlock` сид сбрасывает `alreadyInited`, иначе создание vault падает `needsRecovery`. Чужой iCloud-заголовок ставится заменой `dekCheck`, без второго unlock.
- Пакет: `swift test --package-path Packages/Open2FACore`. Приложение: `xcodebuild -project open2fa.xcodeproj -scheme open2fa -destination 'platform=iOS Simulator,name=iPhone 17' -collect-test-diagnostics never test` (на этой машине iPhone 16 нет; CI берёт iPhone 16 или первый доступный). Покрытие печатается, порога нет.
- Сборка: RealmSwift 20.0.4+ (сейчас 20.0.6) ещё линкуется для одноразового чтения `default.realm`. Версии 10.x не собираются на Xcode 26.4+: s2 специализирует `std::is_pod`. После того как пользователи обновятся, пакет можно убрать. IceCream удалён. Минимальная iOS — 17.0. Тестовый таргет линкует RealmSwift сам: в 20.x библиотека статическая.
- KeychainAccess 4.2.2 лежит локально в `Packages/KeychainAccess` (без unsafe linker flag: Xcode 26 не принимает его у remote-пакета). Тестовый таргет — Swift 6. OTP на CryptoKit, SwiftOTP удалён.
- `screenshots/` (~15 МБ) остаются в git: перевод в LFS переписывает историю.

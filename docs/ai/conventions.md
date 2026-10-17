# Conventions

- ViewModels и сервисы с UI-состоянием — `@MainActor`.
- PBKDF2 не на main: `CryptoService.deriveKey` считает в `Task.detached`.
- Новые пароли (создание и смена): минимум 12 символов, не меньше 4 разных символов, короткий denylist. Импорт backup и unlock старого vault политику не применяют — иначе пользователь не восстановит данные.
- Локализация: ключ = английская строка в `Localizable.strings` (en + ru).
- Секреты, пароли, пути импорта не логировать. `_debugPrint` только в DEBUG.
- Keychain service `com.vladvrublevsky.open2fa.local`: только материал v1 (salt, IV, KVC, params) до миграции. Без iCloud Keychain (`synchronizable(false)`, `whenUnlockedThisDeviceOnly`).
- DEK только в `com.vladvrublevsky.open2fa.biometric` с `.biometryCurrentSet`. Fallback — пароль, не device passcode.
- `UserDefaults.alreadyInited` писать только после успешного создания vault.
- Нет заголовка и нет v1-материала, но есть `alreadyInited` или ciphertext в Realm — не создавать новый vault (`needsRecovery`). Иначе старые аккаунты молча становятся нечитаемыми.
- Удаление аккаунта: IceCream soft-delete, но `account_data` и IV затираются.
- Не возвращать plaintext export. `O2FA_Unencrypted` удалён намеренно.
- Legacy MD5-AES (старый `.o2fa`) — только import, затем сразу re-encrypt текущей схемой.
- Крипто-логику vault держать в `VaultService`, не во ViewModel. Для тестов `VaultService.storage/keychain` подменяются (`KeychainService(inMemory: true)`).
- Новые поля `AccountData` — с значением по умолчанию и `decodeIfPresent`: записи шифруются и синхронизируются между версиями.
- Автофокус полей — `.autofocus(...)` (только Catalyst); `.defaultFocus` на iOS не срабатывает.
- Хост unit-тестов — само приложение: под XCTest `SceneDelegate` не поднимает UI (иначе CloudKit/Keychain без подписи падают).
- Сборка Realm 14.5.2 под Xcode 26 требует `-Wno-invalid-specialization` (`OTHER_CFLAGS`/`OTHER_CPLUSPLUSFLAGS` в командной строке) — до обновления Realm.

---
name: open2fa test coverage
overview: "Покрыть логику приложения unit-тестами (XCTest), основные пользовательские сценарии — UI-тестами (XCUITest, только локально). Сначала добавить швы для DI (CloudKit, биометрия, UserDefaults, пути к файлам), потом писать тесты по слоям. CI: unit + отчёт покрытия без порога."
todos:
  - id: m0-xcode-manual
    content: "Ручные шаги в Xcode (делает человек): open2faTests → Convert to Folder; таргет open2faUITests; схема open2faUITests"
    status: completed
  - id: p1-defaults
    content: 1.1 UserDefaults через одну точку UserDefaultsService.defaults
    status: completed
  - id: p1-cloud
    content: 1.2 Протокол CloudGateway + LiveCloudGateway + InMemoryCloudGateway (DEBUG)
    status: completed
  - id: p1-bio
    content: 1.3 Протокол BiometricAuthenticating + Live + Stub (DEBUG)
    status: completed
  - id: p1-files
    content: "1.4 Пути: ExtensionBridge.folder, VaultStore(url:), RealmMigrator(fileURL:)"
    status: completed
  - id: p1-sync
    content: 1.5 Вынести чистую логику слияния из AccountSyncEngine в SyncMerge
    status: completed
  - id: p1-misc
    content: "1.6 Мелкие швы: ImportViewModel.importData internal, AccountReader с dependencies, KeychainService.failWrites"
    status: completed
  - id: p2-support
    content: "2.0 open2faTests/Support: TestEnvironment, waitUntil, фабрики аккаунтов, быстрая сессия без PBKDF2"
    status: completed
  - id: p2-core
    content: "2.1 Open2FACore: Base32, OTP, AccountData, OTPAuthURL, Backup, FileCrypto"
    status: completed
  - id: p2-models
    content: "2.2 App: Crypto, PasswordPolicy, VaultHeader, модели, ошибки, AccountCloudRecord, Keychain, ExtensionBridge, ForeignBackup, Lock"
    status: completed
  - id: p2-data
    content: 2.3 VaultStore, AccountRepository, RealmMigrator, SyncMerge, SyncCoordinator
    status: completed
  - id: p2-vault
    content: 2.4 VaultService с InMemoryCloudGateway и StubBiometrics
    status: completed
  - id: p2-vm
    content: "2.5 ViewModels: CodesList, AccountEditor, Settings, Login, Import, Export, AppModel, CopyCodeIntent"
    status: completed
  - id: p3-uitest-mode
    content: "3.1 Режим запуска -uiTesting: in-memory граф, фейки, сидинг vault, отключение камеры/анимаций"
    status: completed
  - id: p3-a11y
    content: 3.2 accessibilityIdentifier во вью по таблице
    status: completed
  - id: p3-uitests
    content: "3.3 UI-тесты: page objects + сценарии U1–U16"
    status: completed
  - id: p4-ci
    content: "4. CI: -enableCodeCoverage, вывод отчёта xccov и swift test --enable-code-coverage"
    status: completed
  - id: p5-docs
    content: "5. docs/ai: раздел про тесты, убрать устаревшие упоминания"
    status: completed
isProject: false
---

# План: покрытие open2fa unit- и UI-тестами

Решения, принятые с владельцем (не пересматривать):

- Прод-код **можно** менять ради тестов: швы через DI в `Dependencies`. Поведение приложения не меняется.
- Новые unit-тесты — **XCTest** (как существующие). UI-тесты — XCUITest.
- UI-тесты гоняются **только локально**, отдельной схемой. CI гоняет пакет + unit.
- Покрытие: **отчёт без порога**, CI не падает из-за процента.

## Правила для исполнителя

1. Работай по шагам в порядке todo. После каждого шага — сборка и тесты (команды ниже), коммит отдельным шагом. Не смешивай рефакторинг швов и новые тесты в одном коммите.
2. **Не менять**: форматы `.o2fa`, константы AAD (`VaultHeader.wrapAAD/legacyAAD/checkAAD`, `BackupWriter.backupAAD`), `iterations`, схему CloudKit (`AccountObjectsZone`, `AccountObject`, имена полей), файлы в `Fixtures/`. Если тест не проходит из-за этих значений — тест неправ, а не код.
3. Тесты **никогда** не трогают реальный Keychain, CloudKit, `UserDefaults.standard`, App Group и `Documents/default.realm`. Только `KeychainService(inMemory: true)`, `InMemoryCloudGateway`, `UserDefaults(suiteName:)` и временные папки.
4. Никаких `Task.sleep` для ожидания — только `waitUntil` (шаг 2.0). Исключение — уже существующий `LockControllerTests`, его переписать на `waitUntil`.
5. Новые сторонние зависимости не добавлять.
6. Новый прод-код кладём **в существующие файлы** (указаны в каждом шаге): app-таргет использует классические группы Xcode, новый файл туда надо добавлять руками в `project.pbxproj`. Тестовые папки после шага M0 синхронизируются сами.
7. Стиль — как в окружающем коде: `@MainActor final class ...Tests: XCTestCase`, `async throws` тесты, `XCTUnwrap`, `do { ...; XCTFail() } catch Error.case {}`.
8. PBKDF2 (600 000 итераций) — ~0.3–1 c на вызов в симуляторе. Реальный `unlock`/`create`/`verifyPassword` только там, где проверяется пароль. Иначе — `TestVault.fastSession` (шаг 2.0).
9. Если что-то в плане расходится с кодом (переименовали тип, поменялась сигнатура) — остановись и спроси, не угадывай.

### Команды

```bash
swift test --package-path Packages/Open2FACore
```

```bash
xcodebuild -project open2fa.xcodeproj -scheme open2fa -destination 'platform=iOS Simulator,name=iPhone 16' OTHER_CFLAGS=-Wno-invalid-specialization OTHER_CPLUSPLUSFLAGS=-Wno-invalid-specialization CODE_SIGNING_ALLOWED=NO test
```

Один класс: добавить `-only-testing:open2faTests/VaultTests`. UI-тесты (после M0): `-scheme open2faUITests`.

## Текущее состояние (на коммите cef95c1)

- Пакет `Packages/Open2FACore`: `OTPTests`, `OTPAuthURLTests`, `BackupTests` (RFC-векторы, golden-файлы).
- `open2faTests` (хост — само приложение): `VaultTests`, `GoldenTests`, `LockControllerTests`, `ForeignBackupTests`, `QRTests`, `TOTPTests`, `OTPAuthURLTests`. `TOTPTests`/`OTPAuthURLTests` дублируют пакетные — оставить, не расширять; новые тесты Open2FACore писать в пакет.
- UI-тестов нет. `accessibilityIdentifier` нет ни одного.
- `SceneDelegate` под XCTest не поднимает UI (`XCTestConfigurationFilePath`); `AppDelegate` под XCTest не трогает `Dependencies.live`. Сохранить это поведение.

Что мешает тестам сейчас:

| Проблема | Где | Решение (фаза 1) |
|---|---|---|
| Статический `CloudKitService` | `VaultService`, `SettingsModel`, `LoginViewModel`, `SyncCoordinator` | `CloudGateway` в `Dependencies` |
| Статический `BiometricAuthService`, `LAContext().biometricType` | `VaultService`, `AppModel`, `LoginViewModel`, `AuthView`, `SecureEntryView` | `BiometricAuthenticating` в `Dependencies` |
| `UserDefaults.standard` напрямую в ~10 местах | `UserDefaultsService`, `AppModel`, `SettingsModel`, `SyncCoordinator`, `RealmMigrator`, `AppSettings` | одна точка `UserDefaultsService.defaults` |
| Жёсткие пути | `ExtensionBridge.file`, `VaultStore.storeURL`, `RealmMigrator.legacyFileURL` | параметр URL |
| Логика CKSyncEngine внутри private-класса | `AccountSyncEngine.apply/resolve` | чистый `SyncMerge` |
| `fileImportHandler` требует security-scoped URL | `ImportViewModel` | `importData(_:)` → internal |
| `AccountReader` берёт `Dependencies.live` | `CopyCodeIntent.swift` | параметр `dependencies` |
| `AddCodeView` сам открывает сканер камеры | `AddCodeView.startup()` | выключать в режиме UI-тестов |

---

## M0. Ручные шаги в Xcode (делает человек, не модель)

Модель **не редактирует** `project.pbxproj` для создания таргетов/схем — попросить владельца:

1. Xcode 16+: в навигаторе ПКМ по группе `open2faTests` → **Convert to Folder**. После этого новые файлы в `open2faTests/` попадают в таргет сами.
   - Если Xcode пишет «folders on disk and groups in Xcode must match exactly» про `Fixtures`: сначала ПКМ по `open2faTests` → **Add Files to "open2fa"…** → папка `open2faTests/Fixtures`, Action: *Reference files in place*, Groups: *Create groups*, Targets: снять все галочки → Add. Затем снова Convert to Folder. `GoldenTests` читает фикстуры по `#filePath`, а не из бандла, поэтому членство в таргете для них не важно.
2. File → New → Target → **UI Testing Bundle**: имя `open2faUITests`, Target to be Tested = `open2fa`, Swift. Папку тоже сделать синхронизируемой.
3. Product → Scheme → New Scheme: `open2faUITests`, Test = только `open2faUITests`, **Shared**. Из схемы `open2fa` UI-таргет **не** добавлять (CI его не гоняет).
4. Проверить, что `open2faTests` видит `RealmSwift` (нужно для `RealmMigratorTests`): в тестовом файле `import RealmSwift` собирается. Если нет — добавить RealmSwift в Frameworks тестового таргета.

---

## Фаза 1. Швы для тестов (прод-код)

Каждый подшаг: приложение собирается, все старые тесты зелёные, поведение без изменений.

### 1.1 UserDefaults — одна точка

Файл: `open2fa/Services/UserDefaultsService.swift`.

- Добавить `nonisolated(unsafe) static var defaults: UserDefaults = .standard` и использовать его в `set/get`.
- Добавить типизированные хелперы для `AppSettings.SettingsKeys`: `double(_:)`, `bool(_:)`, `date(_:)`, `set(_:for:)` (Bool/Double/Date?).
- Заменить **все** прямые `UserDefaults.standard` в: `AppModel` (timeout, widgetNames, autofill), `SettingsModel`, `SyncCoordinator.noteSyncSuccess`, `RealmMigrator`, `AppSettings`.
- `@AppStorage` во вью (`PreferencesView`, `CodePreview`, `TimeoutSettingsView`) не трогать: вью в unit-тестах не участвуют, а UI-тесты работают в отдельном процессе со стандартным доменом (сбрасывается при запуске, шаг 3.1).
- `Dependencies.make(...)` получает параметр `defaults: UserDefaults = .standard` и присваивает `UserDefaultsService.defaults = defaults`.

Почему не полный DI: `UserDefaultsService` читается из ~10 мест, включая `KeychainService`, `BiometricAuthService`, `AuthView`. Одна точка переключения даёт изоляцию тестов без переписывания всех сигнатур. Тесты в Xcode по умолчанию идут последовательно в одном процессе — этого достаточно.

### 1.2 CloudGateway

Файл: `open2fa/Services/CloudKitService.swift` (дописать в конец).

```swift
protocol CloudGateway: AnyObject, Sendable {
    func checkAccountStatus() async throws -> CKAccountStatus
    func fetchVaultHeader() async throws -> VaultHeader?
    func claimVaultHeader(_ header: VaultHeader) async throws -> VaultHeader
    func pushVaultHeader(_ header: VaultHeader) async throws
    func fetchPublicEncryptData() async throws -> [PublicEncryptData]
    func deleteAllAccounts() async throws
    func deleteAllVaultMetadata() async throws
}
final class LiveCloudGateway: CloudGateway { /* каждый метод вызывает CloudKitService.<тот же метод> */ }
```

`#if DEBUG` — `InMemoryCloudGateway` (класс, `@unchecked Sendable`, состояние под `NSLock` или `@MainActor`):

- `var header: VaultHeader?`, `var publicData: [PublicEncryptData] = []`, `var accountStatus: CKAccountStatus = .available`.
- `var error: Error?` — если задан, **каждый** метод бросает его (имитация офлайна).
- Счётчики вызовов: `claimCount`, `pushCount`, `deleteAccountsCount`, `deleteMetadataCount`.
- Семантика как у CloudKit-версии: `claim` возвращает существующий заголовок, если он есть, иначе сохраняет переданный; `push` бросает `VaultUnlockError.headerConflict`, если `header.revision >= new.revision`; `deleteAllVaultMetadata` обнуляет `header` и `publicData`.

Внедрение:

- `Dependencies`: новое поле `let cloud: any CloudGateway`; `make(...)` получает `cloud: any CloudGateway = LiveCloudGateway()`. `.test()`/`.preview()` — `InMemoryCloudGateway()`.
- `VaultService(keychain:storage:cloud:cloudEnabled:)` — все `CloudKitService.` → `cloud.`.
- `SettingsModel(..., cloud:)`, `SyncCoordinator(storage:cloud:syncingEnabled:)` (`deleteRemoteData`, `refreshAccountStatus`), `LoginViewModel` — через `app.dependencies.cloud`.
- После шага `grep -rn "CloudKitService\." open2fa` должен находить вызовы только в `LiveCloudGateway`.

### 1.3 BiometricAuthenticating

Файл: `open2fa/Services/BiometricAuthService.swift`.

```swift
@MainActor protocol BiometricAuthenticating: AnyObject {
    var biometryType: LABiometryType { get }
    func authenticatedContext() async throws -> LAContext
}
final class LiveBiometrics: BiometricAuthenticating { /* обёртка над BiometricAuthService */ }
#if DEBUG
final class StubBiometrics: BiometricAuthenticating {
    var biometryType: LABiometryType = .faceID
    var result: Result<Void, Error> = .success(())
    private(set) var calls = 0
    func authenticatedContext() async throws -> LAContext { calls += 1; try result.get(); return LAContext() }
}
#endif
```

`KeychainService(inMemory: true)` игнорирует `LAContext`, поэтому пустой `LAContext()` подходит. Проверку `storageLocalKeychainEnable` оставить в `LiveBiometrics` как сейчас.

Внедрение: `Dependencies.biometrics`; `VaultService.unlockWithBiometrics`, `AppModel.reauthenticate`, `LoginViewModel` (`availableBiometricAuth` из `biometryType`; посмотреть, как `LocalAuthentication+BiometricType.swift` превращает тип в строку, и переиспользовать), `AuthView.auth()` (через `app.dependencies.biometrics`). `SecureEntryView.biometricSymbol` можно оставить.

### 1.4 Пути к файлам

- `ExtensionBridge` (в `ForeignBackup.swift`): `writeWidget`, `writeAutofill`, `readWidget` получают `folder: URL` (по умолчанию — App Group как сейчас) и `updatesCredentialStore: Bool = true` для `writeAutofill` (в тестах `false`, чтобы не трогать `ASCredentialIdentityStore`). `Dependencies.extensionFolder: URL`; `AppModel.publishExtensions` и `SettingsModel.setWidgetNames/setAutofill` передают его.
- `VaultStore.init(inMemory:)` → `init(inMemory: Bool, url: URL? = nil, legacyRealmURL: URL? = nil)`. `url == nil` → `storeURL()` как сейчас. `legacyRealmURL == nil` → `RealmMigrator.legacyFileURL`.
- `RealmMigrator`: `migrateIfNeeded(into:fileURL:defaults:)`, `deleteLegacyFileIfPending(fileURL:defaults:)`, `hasUnmigratedFile(fileURL:defaults:)` с дефолтами, равными текущему поведению. `VaultService.state()/unlock()` и `AppModel` вызывают варианты по умолчанию — поведение не меняется.

### 1.5 SyncMerge

Файл: `open2fa/Data/SyncCoordinator.swift`. Вынести из `AccountSyncEngine` чистые функции без CloudKit-движка:

```swift
enum SyncMerge {
    /// fetchedRecordZoneChanges: какие записи записать в хранилище.
    static func incoming(remote: [AccountRecord], deletedIDs: [String],
                         local: (String) -> AccountRecord?, now: Date) -> [AccountRecord]
    /// sentRecordZoneChanges, успешные: systemFields + needsSync = false.
    static func saved(_ saved: [(id: String, systemFields: Data)], local: (String) -> AccountRecord?) -> [AccountRecord]
    enum Conflict: Equatable { case keepLocal(AccountRecord), takeRemote(AccountRecord) }
    /// serverRecordChanged.
    static func resolve(local: AccountRecord?, remote: AccountRecord) -> Conflict
}
```

`AccountSyncEngine.apply(...)` и `resolve(...)` вызывают `SyncMerge`, оставляя у себя только преобразование `CKRecord` ↔ `AccountRecord`, фильтр по `recordType`/`zoneID` и `engine.state.add(...)`. Логику переносить **один в один** (включая `local.modifiedAt > remote.modifiedAt` и `max(local.modifiedAt, now)`).

### 1.6 Мелкие швы

- `ImportViewModel`: `private func importData` → `func importData(_ data: Data) async` (internal). Отдельно: в `fileImportHandler` заменить `guard file.startAccessingSecurityScopedResource()` на паттерн из `AddCodeView.importImage` (`let accessing = ...; defer { if accessing { stop } }`) — иначе не-scoped URL даёт `readFailed`. Это правка поведения: вынести в отдельный коммит `fix:`.
- `CopyCodeIntent.swift`: `AccountReader.code(named:)` → `static func code(named:dependencies:biometrics:) async throws -> String?`, `private enum` → `enum` (internal). `perform()` передаёт `.live`.
- `KeychainService`: в in-memory режиме флаг `var failWrites = false` (только `#if DEBUG`); при `true` `setKey` бросает. Нужен для ветки отката в `SettingsModel.onChangeLocalKeychain`.
- `AccountEditorModel.publish()` запускает `Task { await reload() }`. Сохранить задачу: `private(set) var pendingReload: Task<Void, Never>?` — тесты могут `await editor.pendingReload?.value`. То же для `SettingsModel` (две задачи из `init`) — `private(set) var startupTask: Task<Void, Never>?`, объединяющая обе.

---

## Фаза 2. Unit-тесты

Ориентир: каждая ветка `if/guard/switch/catch` в `Services/`, `Data/`, `ViewModels/`, `App/`, `Models/` и в пакете проверена хотя бы одним тестом. Вью (`Views/`) unit-тестами не покрываем — это UI-тесты.

### 2.0 Тестовая инфраструктура — `open2faTests/Support/`

`TestEnvironment.swift`:

- `@MainActor func makeTestDependencies(clock: any AppClock = ManualClock(...), cloud: InMemoryCloudGateway = .init(), biometrics: StubBiometrics = .init(), cloudEnabled: Bool = false) -> TestDeps` — `Dependencies.make(inMemory: true, ...)` + `UserDefaults(suiteName: "open2fa.tests.\(UUID())")` + временная `extensionFolder`. `TestDeps` хранит ссылки на фейки, `defaults`, папку; `tearDown()` удаляет suite (`removePersistentDomain`) и папку, возвращает `UserDefaultsService.defaults = .standard`.
- Базовый класс `@MainActor class AppTestCase: XCTestCase` с `env: TestDeps!`, `setUp`/`tearDown`. Существующие `VaultTests`, `GoldenTests` перевести на него (сейчас они пишут в `UserDefaults.standard`).

`Wait.swift`:

```swift
@MainActor func waitUntil(timeout: TimeInterval = 2, file: StaticString = #filePath, line: UInt = #line,
                          _ condition: @MainActor () -> Bool) async
```
Опрос каждые 10 мс через `Task.yield()` + `try? await Task.sleep(for: .milliseconds(10))`, по таймауту — `XCTFail`. Это единственное место, где допустим sleep.

`Fixtures.swift`:

- `enum Sample`: `secretBase32 = "JBSWY3DPEHPK3PXP"`, `secret: Data`, `totp(name:issuer:)`, `hotp(counter:)`, `steam()`, `rfcSecret = Data("12345678901234567890".utf8)`.
- `enum TestVault`:
  - `password = "correct horse battery"`.
  - `fastSession(storage:) throws -> VaultSession` — как в `AppModel.preview()`: фиксированный DEK `0x11…`, KEK `0x22…`, заголовок с `iterations = VaultService.iterations`, `saveVaultHeader`. Пароля у такой сессии нет: `verifyPassword` вернёт `false`.
  - `realSession(vault:) async throws -> VaultSession` — `vault.unlock(password:saveKey:false, enforcePolicy:true)`.
  - `unlockedApp(env:accounts:) async throws -> AppModel` — `AppModel` + `installPreviewSession(fastSession)` + `editor.add` / `repository.importAll`.
- Перенести сюда `MigrationPayloadFixture` из `VaultTests.swift` и `seedV1Vault` (сделать `static func seedV1Vault(keychain:storage:password:accounts:) throws -> Data`).

### 2.1 Пакет Open2FACore (`Packages/Open2FACore/Tests/Open2FACoreTests/`)

Перед написанием прочитать `Transfer/BackupFormats.swift` и `Transfer/FileCrypto.swift`.

**`Base32Tests`** (новый)
- RFC 4648 §10: `"MY======"`→`"f"`, `"MZXQ===="`→`"fo"`, `"MZXW6==="`→`"foo"`, `"MZXW6YQ="`→`"foob"`, `"MZXW6YTB"`→`"fooba"`, `"MZXW6YTBOI======"`→`"foobar"`.
- То же без `=`, в нижнем регистре, с пробелами — тот же результат.
- `"MZXW1"` (символ `1`), `"!!"`, `""`, `"===="` → `nil`.
- `base32EncodedString` для `"foobar"` = `"MZXW6YTBOI"` (без паддинга); round-trip для длин 1…40 случайных байт.

**`OTPTests`** (дополнить)
- `totp`/`hotp`: `digits` 5 и 9 → `nil`; `period` 0 → `nil`; пустой секрет → `nil`.
- 7 цифр: длина 7, ведущие нули сохраняются (`String(format: "%0*u")`) — RFC-вектор `1111111109` → `"07081804"` уже покрывает 8; добавить 7-значный вариант и проверить длину.
- HOTP SHA256/SHA512: длина и стабильность (одинаковый результат при повторе).
- `steam`: длина 5, все символы из `"23456789BCDFGHJKMNPQRTVWXY"`; одинаков в пределах 30-секундного окна (t=60 и t=89); пустой секрет → `nil`. Golden-значение для `rfcSecret` при t=59: вычислить один раз, вписать в тест с комментарием `// golden, recorded from implementation`.

**`AccountDataTests`** (новый)
- `code(at:)`: TOTP = `OTPCode.totp(...)` с параметрами аккаунта; HOTP = `OTPCode.hotp(counter:)`; `steam = true` перекрывает тип.
- `upcomingCode(at:)`: `nil` при остатке ≥ 5 c; равен коду следующего шага при остатке < 5 c; всегда `nil` для HOTP.
- `counter(at:)`: `floor(t / period)`; `period = 0` не падает (`max(period,1)`).
- `sameIdentity`: совпадают secret+issuer+name → true; любое отличие → false; разные `id` не важны.
- `Comparable`: избранные раньше; затем `sortOrder`; затем `creation_date`.
- Codable round-trip со всеми полями; декодирование старого JSON без `digits/period/algorithm/sortOrder/isFavorite/tags/steam/counter` → значения по умолчанию.
- Конвертация legacy `CoreOpen2FA_AccountData` → `AccountData` (TOTP, HOTP с counter, некорректный base32 → `nil`) — найти инициализатор в `BackupFormats.swift`.

**`OTPAuthURLTests`** (дополнить)
- Метка без издателя (`otpauth://totp/alice?secret=...`) → `issuer == ""`, `name == "alice"`.
- `issuer=` в query перекрывает издателя из метки.
- Пустой аккаунт в метке (`otpauth://totp/GitHub:?secret=...`) → `name == "GitHub"`.
- `OTPAUTH://TOTP/...` (регистр) парсится.
- Процент-кодирование: `otpauth://totp/Example%20Co:alice%40example.com?...` → `issuer == "Example Co"`, `name == "alice@example.com"`.
- Границы: `digits` 6/7/8 ок, 5/9/`abc` → `.invalidParameter("digits")`; `period` 1 и 300 ок, 0/301 → `.invalidParameter("period")`; `algorithm=sha256`/`SHA512` ок.
- HOTP: `counter=abc` → `.invalidParameter("counter")`; для TOTP `counter` игнорируется.
- `issuer=Steam` → `steam == true`.
- `otpauth://unknown/...` → `.notOTPAuth`; `secret=` пустой/пробелы → `.missingSecret`.
- `uri` не содержит параметров со значениями по умолчанию; round-trip `OTPAuthURL(string: x.uri) == x` для TOTP со всеми нестандартными параметрами.
- `errorDescription` не `nil` у каждого случая `ParseError`.

**`BackupTests`** (дополнить)
- `BackupReader`: случайные байты, `{}`, `[]` → `.wrongFormat`.
- v8: изменить `exportKDF.iterations` → `.wrongPassword`; испортить 1 байт `accounts` → `.wrongPassword`; соль не base64 → `.wrongPassword`.
- v7-файл только с KVC (без `accounts`) → `[]` при верном пароле, `.wrongPassword` при неверном (собрать как `makeV7` в `GoldenTests`, но без `accounts`).
- legacy: неверный пароль → `.wrongPassword`.
- `BackupWriter.seal([])` → читается как `[]`.
- `KDFParams.isAllowed`: `.legacy` и `.current` → true; выдуманные параметры → false.
- `FileCrypto`: seal/open round-trip; неверный AAD → `nil`; `saltData` (base64 / строка / пустая строка).

### 2.2 App: модели и сервисы без хранилища (`open2faTests/`)

**`CryptoServiceTests`**
- `randomBytes(n).count == n`; два вызова различаются.
- `constantTimeEqual`: равные → true; отличие в одном байте → false; разная длина → false; два пустых → false.
- `deriveKey`: детерминирован; меняется от соли и от пароля; пустой пароль / пустая соль / `iterations: 0` → `CryptoError.derivationFailed`. Брать `iterations: 1000`, не 600 000.
- `encrypt`/`decrypt` (cipherVersion = `KDFParams.current.cipherVersion`): round-trip с AAD и без; неверный AAD → `nil`; чужой ключ → `nil`; испорченный тег → `nil`; `iv` 11 байт → `nil`; `payload` ≤ 16 байт → `nil`.
- `decrypt(cipherVersion: 1)` читает CryptoSwift-GCM (как `seedV1Vault`) через `legacyKey`; без `legacyKey` — через основной ключ.
- `wipe()` → последующий `decrypt` возвращает `nil`.
- `seal`/`open` (статические) round-trip; неверный AAD → `nil`; мусор → `nil`.
- `openKVC`: верный KVC → true; чужой ключ → false.
- `saltData(stored:isBase64:)`: base64, строка, пустая строка, невалидный base64.

**`PasswordPolicyTests`**
- 11 символов → «at least 12»; `"aaaaaaaaaaab"` → «too simple»; `"PasswordPassword"` → «too common» (регистр не важен); `"correct horse battery"` → `nil`; 12 эмодзи из 4+ разных → `nil` (считаются `Character`).

**`VaultHeaderTests`**
- `makeWrappedDEK`/`unwrapDEK` round-trip; чужой KEK → `nil`.
- `dekMatches`: свой DEK → true; случайный → false.
- `legacyWrapped` round-trip; `legacyWrapped == nil` → `unwrapLegacyKey == nil`.
- `isSupported`: дефолт → true; `formatVersion = 3` → false; `minReaderVersion = 3` → false; `iterations = 4096` → false.
- Codable round-trip.
- CloudKit: `CKRecord(recordType: VaultHeader.recordType, recordID: CKRecord.ID(recordName: VaultHeader.recordName))` создаётся без сети; `fill` → `VaultHeader(record:)` == исходный; запись без `payload` → `nil`; неподдерживаемый заголовок → `nil`.

**`ModelTests`**
- `AccountRecord.isLive`: удалён → false; пустой `accountData` → false; иначе true.
- `AccountCurrentCode.init(_:currentCode:now:)` переносит все поля; `hotpCounter == account.counter`; `remaining(at:)` при t=0 → 30, t=29.5 → 0.5, `period = 0` не падает.
- `AccountCurrentCode` `Comparable`: избранные первыми, затем по дате.
- `AccountEditorError`, `TransferError`: `errorDescription` не пустой у каждого случая.
- `VaultUnlockError.userFacingMessage` не пустой у каждого случая (`weakPassword("x")` возвращает ключ).
- `LoginViewModel.errorType.from`: таблица для всех 9 случаев `VaultUnlockError`.
- `GAuthImportResult.summary`: только imported; с skippedHOTP; с failed (3 строки).
- `IssuerIcon.symbol`: по одному кейсу на ветку + пустой → `lock.shield`, неизвестный → `key`.
- `AppSettings.init`: пустой domain → `lockTimeout == 60` (iOS); существующее значение не перезаписывается.
- `O2FADocument`, `PublicEncryptData`: прочитать файлы; round-trip кодирования; `PublicEncryptData(record:)` из собранного `CKRecord`.

**`AccountCloudRecordTests`**
- `makeRecord` → `decode`: все поля совпадают, `needsSync == false`, `systemFields` не пустой.
- `decode` фоллбэки: нет поля `id` → `recordName`; нет `modifiedAt` → `.distantPast` (у локального `CKRecord` `modificationDate == nil`); нет `cipherVersion` → 1; нет `isDeleted` → false; нет `iv`/`account_data` → пустые `Data`.
- `makeRecord` с `systemFields` от другой записи сохраняет её `recordID`.
- `recordID(_:)` в зоне `AccountObjectsZone`; `recordType == "AccountObject"` (защита схемы).

**`KeychainServiceTests`** (`inMemory: true`)
- `setKey` → `getKey(context: LAContext())` возвращает ключ, `biometricKeyStored == true`; `removeKey` → `nil`, флаг false.
- `setSalt/getSalt`, `setIV_KVC/getIV_KVC`, `setKVC/getKVC`; `hasV1Vault` зависит только от KVC.
- `loadParams`: ничего нет → `.legacy`; сохранённые неразрешённые → `.legacy`; `.legacy` round-trip.
- `apply(PublicEncryptData)` заполняет все четыре значения.
- `removeV1Items` удаляет v1 и ключ; `reset` то же + флаг.
- `failWrites = true` → `setKey` бросает.

**`ExtensionBridgeTests`** (временная папка, `updatesCredentialStore: false`)
- `writeWidget(enabled: true)` → `readWidget` возвращает issuer/name/favorite; `enabled: false` → файл удалён.
- `writeAutofill(enabled: true)` пишет только живые записи, подставляет метки; для записи без метки — пустые строки.
- В JSON автозаполнения **нет** открытого секрета: base32 и base64 секрета не встречаются в байтах файла.
- `writeAutofill(enabled: false)` → файл удалён.

**`ForeignBackupTests`** (дополнить)
- 2FAS: `services[].otp.account/issuer/digits/period/algorithm/tokenType`; HOTP с counter; сервис без `otp` пропускается.
- Raivo: `kind`, `timer` строкой, `digits` строкой, `counter` строкой.
- Bitwarden: `login.totp` как `otpauth://`; как голый base32; элементы без `totp` пропускаются; только такие → `.nothingToImport`.
- Generic: `{"codes":[{"otpauth":"otpauth://..."}]}`; `[{"uri":"otpauth://..."}]`; элемент без otpauth пропускается.
- Aegis зашифрованный (`header.slots` не пуст) → `.wrongFormat`; Aegis HOTP с counter.
- andOTP HOTP с counter.
- Невалидный секрет в любом формате → `.wrongFormat`.
- Неизвестный JSON-объект, массив без нужных ключей, не-JSON текст без otpauth → `.wrongFormat`.
- Список otpauth с пустыми строками и `\r\n`; строка без `otpauth://` пропускается; список из одних невалидных → ошибка `OTPAuthURL.ParseError`.
- `issuer = "Steam"` → `steam == true`; пустое имя → имя = issuer; `algorithm: "SHA256"` → `.sha256`.

**`LockControllerTests`** (переписать на `waitUntil`, дополнить)
- iPhone: inactive → active до таймаута → `restores == 1`, `locks == 0`.
- iPhone: после таймаута, биометрия включена, `reauthenticate → true` → restore; `→ false` → lock.
- iPhone: после таймаута, биометрия выключена → lock, `reauthenticate` не вызывался.
- iPhone: background → wipe.
- Mac: `tick()` в фокусе ничего не делает даже через час; inactive → active до таймаута → restore без wipe.
- `timeout = 0`: любой возврат через 1 c → lock.
- Повторный inactive обновляет `resignDate` (таймаут считается от последнего ухода).

**`QRTests`** (дополнить): `decode(data:)` для мусорных байт → `[]`; `QRImageEncoder.image(for: "")` не падает.

### 2.3 Данные

**`VaultStoreTests`** (in-memory, кроме отмеченных)
- `upsert` вставляет; повторный с тем же `id` обновляет (одна запись); пустой массив — ничего и без уведомления.
- `upsert` шлёт `.vaultStoreDidChange` с `object == store` (`XCTNSNotificationExpectation`).
- `account(id:)` для неизвестного → `nil`; `hasLiveCiphertext` (только tombstone → false).
- Заголовок: `save` → `vaultHeader()` равен; повторный `save` заменяет; неподдерживаемый → `vaultHeader() == nil`; `deleteVaultHeader`.
- `commitMigration`: обновляет blob/iv/cipherVersion, ставит `needsSync`; затирает данные tombstone; сохраняет заголовок; шлёт уведомление; неизвестный id пропускается.
- `applyUpdates`: tombstone не трогает; живые обновляет.
- На диске (временная папка, `VaultStore(inMemory: false, url:, legacyRealmURL: <несуществующий>)`): данные переживают пересоздание store; файл с мусором вместо SQLite → `migrationFailed == true`, store работает (in-memory фоллбэк), `VaultService.unlock` → `.needsRecovery`.

**`AccountRepositoryTests`** (`TestVault.fastSession`)
- `add` → запись в storage зашифрована (`cipherVersion == current`, `needsSync`, `accountData` не содержит секрет), `lastAccounts` отсортирован.
- `update` сохраняет `systemFields` существующей записи.
- `delete` → tombstone с пустыми данными; неизвестный id — без ошибки.
- `importAll` добавляет все; до `bind` → `.cryptoFailure`.
- `add`/`update`/`importAll` после `suspendCrypto()` → `.cryptoFailure`; после `resume` снова работают.
- `account(id:)` расшифровывает; без crypto → `nil`.
- `liveAccounts()` при одной нерасшифровываемой записи → `.incompleteVault`; без DEK → `.cryptoFailure`.
- `refresh()` считает `undecryptableCount`, `lastAccounts` без битых.
- `refresh()` апгрейдит v1-запись (seed через `legacyKey`) до `KDFParams.current.cipherVersion`.
- Внешний `storage.upsert` → `onChange` вызывается (`waitUntil`).
- `close()` → `onChange` больше не вызывается; `accounts` stream завершается (`for await` выходит).
- `accounts` stream отдаёт снимок после `refresh()`.

**`RealmMigratorTests`** (временная папка + suite defaults; `import RealmSwift`)
- Файла нет → `done = true`, store пуст.
- Realm с 3 `AccountObject` (1 удалённый) + `VaultHeaderObject` → 3 записи, у удалённой `needsSync == false`, у живых `true`, `modifiedAt == .distantPast`; заголовок сохранён; `done` и `pendingDelete` выставлены.
- Неподдерживаемый заголовок в Realm → в store не сохранён, миграция успешна.
- Повторный вызов при `done` ничего не делает.
- `hasUnmigratedFile`: файл есть и не `done` → true.
- `deleteLegacyFileIfPending`: удаляет `.realm`, `.lock`, `.note`, `.management`, сбрасывает флаг; без флага ничего не удаляет.
- Создание Realm-файла в тесте: `Realm(configuration: .init(fileURL:, schemaVersion: 2, objectTypes: [AccountObject.self, VaultHeaderObject.self]))`, `realm.write { realm.add(...) }`, затем освободить ссылку (`autoreleasepool`).

**`SyncMergeTests`**
- `incoming`: удалённая новее локальной → берётся; локальная новее → пропуск; локальной нет → берётся.
- `incoming` удаление существующей → tombstone, пустые `iv`/`accountData`, `needsSync == false`, `modifiedAt == max(local, now)`; удаление неизвестной → ничего.
- `saved`: `systemFields` записан, `needsSync == false`; неизвестный id пропущен.
- `resolve`: локальной нет → `takeRemote`; локальная новее → `keepLocal` с `systemFields` сервера и `needsSync == true`; сервер новее или равен → `takeRemote`.

**`SyncCoordinatorTests`** (`syncingEnabled: false`, `InMemoryCloudGateway`)
- `start`/`startIfEnabled`/`pull`/`stop` при выключенном синке не падают.
- `pushAll` ставит `needsSync` всем записям, которые его не имели.
- `deleteRemoteData` вызывает `deleteAllAccounts` и `deleteAllVaultMetadata` по разу; ошибка фейка пробрасывается.
- `refreshAccountStatus` берёт статус из фейка; при ошибке → `nil`.
- `handleRemoteNotification([:])` → false.

### 2.4 VaultService (`VaultTests` — дополнить; фейки из 2.0)

- `state()`: пусто → `.uninitialized`; v1-материал → `.v1`; заголовок → `.v2`.
- `create` с `saveKey: true` → ключ в Keychain; `false` → нет.
- `unlockV2` с `saveKey: true` при `biometricKeyStored == true` не перезаписывает ключ (положить в Keychain другой ключ заранее, проверить, что остался он).
- Смена пароля на другом устройстве: локальный заголовок старый, в фейке заголовок с `revision + 1`, тем же DEK и новым паролем; `cloudEnabled: true` → unlock новым паролем успешен, локальный заголовок заменён; `cloudEnabled: false` → `.wrongPassword`; в облаке чужой DEK → `.wrongPassword`.
- Миграция v1 с облаком: облако пустое → заголовок занят (`cloud.header != nil`, `claimCount == 1`); в облаке заголовок другого устройства с тем же паролем → сессия получает **его** DEK, записи перешифрованы им; заголовок с другим паролем → `.wrongPassword`, состояние осталось `.v1`; `cloud.error = URLError(.notConnectedToInternet)` → `.cloudUnavailable`, состояние `.v1`, Keychain v1 цел.
- Миграция с нерасшифровываемой v1-записью → `.incompleteVault`, состояние `.v1`, записи не тронуты.
- Миграция при `params != .legacy` → `.needsRecovery`.
- Миграция `saveKey: false` → ключа в Keychain нет.
- `session(using:)`: v2 + ключ → сессия; нет ключа → `.keyNotSaved`; чужой ключ → `.wrongPassword` и ключ удалён; v1 → `.needsPassword`; пусто → `.needsRecovery`.
- `unlockWithBiometrics`: stub success → сессия; stub failure → ошибка stub-а пробрасывается.
- `verifyPassword`: верный → true; неверный → false.
- `changePassword` с облаком: в фейке новый заголовок; фейк бросает `.headerConflict` → ошибка пробрасывается, локальный заголовок прежний; фейк бросает другую ошибку → `.cloudUnavailable`, локальный прежний.
- `refreshHeaderFromCloud`: облако выключено → `nil`; новее и тот же DEK → возвращён и сохранён; та же ревизия → `nil`; чужой DEK → `nil`.

### 2.5 ViewModels и AppModel

Все — через `AppTestCase` и `TestVault.unlockedApp`, где не проверяется пароль.

**`CodesListModelTests`** (`ManualClock`)
- `apply` строит коды, равные `OTPCode.totp` на время часов; `undecryptableCount` выставлен.
- `rebuild` после `clock.advance(30)` меняет код; внутри шага — нет.
- `visible()`: пустой/пробельный запрос → все; по имени, издателю, тегу; без учёта регистра и диакритики (`"cafe"` находит `"Café"`).
- `accountData(id:)`; `setActive(true)` пересобирает; `wipe()` чистит всё и `isActive == false`.

**`AccountEditorModelTests`**
- `add`: имя из пробелов → `.emptyName`; невалидный base32 → `.incorrectSecret`; `digits: 9` → `.incorrectSecret`; валидный → в `codes`, `sortOrder = max + 1`; `period: 0` → сохраняется 1; без crypto (`repository.suspendCrypto()`) → `.cannotEncrypt`.
- `edit`: пустое имя → `.emptyName`; изменение сохраняется в storage (новый `AccountRepository` читает новое имя), `modified_date` увеличился.
- `delete` убирает из `codes`.
- `advanceHOTP`: counter +1, код меняется; для TOTP — no-op.
- `setFavorite(true)` → аккаунт первый в `codes`.
- `move(idsInOrder:)` → `sortOrder` = индексам, порядок `codes` совпадает.
- `previewImport`: дубликат (`sameIdentity`) пропущен, `skipped == 1`; `commitImport` пустого — no-op.
- `importFromGAuth`: мусорная строка → `failed: 1`; `algorithm: MD5 (4)` → failed; `type: 0` → failed; `digits` 1 → 6, 2 → 8 (через `MigrationPayloadFixture`).
- После операций дождаться `await editor.pendingReload?.value`.

**`SettingsModelTests`** (`InMemoryCloudGateway`, `SyncCoordinator(syncingEnabled: false)`; после `init` — `await settings.startupTask?.value`)
- `init` читает флаги из defaults; `cloudSyncAvailable` false при `accountStatus = .noAccount`; `isCloudAlreadyUsed` true при заголовке или `publicData` в фейке.
- `onChangeLocalKeychain(true)` → ключ в Keychain, флаг; `failWrites` → откат: `isEnableLocalKeychain == false`, `showKeychainText == true`, следующий вызов игнорируется; `(false)` → ключ удалён.
- `onChangeCloudSync(true)`, облако не использовалось → флаг `cloudSync`, `claimCount == 1`, `isCloudAlreadyUsed`.
- `onChangeCloudSync(true)`, в облаке заголовок с тем же DEK → `showCloudChoiceAlert`, `cloudMergeAllowed == true`; с чужим DEK → `cloudMergeAllowed == false`; фейк бросает → `cloudErrorMessage` и откат тумблера.
- `mergeWithCloud`: не разрешено → сообщение, откат; удалённый новее → `onSession` получил новый заголовок; локальный новее → `pushCount == 1`; ошибка push → флаг `cloudSync` false, сообщение.
- `replaceCloudAndEnable` → `deleteMetadataCount == 1`, затем заголовок занят заново.
- `deleteRemoteData` → флаги сброшены; ошибка → сообщение.
- `stopCloudSync` → флаг false.
- `syncStatusText`: ошибка синка; дата последнего синка из defaults; статус не `.available`; дефолт.
- `exportBackup`: неверный пароль → `TransferError.wrongPassword`; верный (нужна `realSession`) → `BackupReader` читает файл тем же паролем, `count` совпадает, `lastBackup` записан, `backupReminder == false`; нерасшифровываемая запись → `.incompleteVault`.
- `backupReminder` (через `init`): облако включено → false; dismissed до будущей даты → false; нет `lastBackup` и `alreadyInited` → true; `lastBackup` 15 дней назад → true, 13 дней → false.
- `dismissBackupReminder` → дата ≈ now + 14 дней.
- `setHideCodes`/`setWidgetNames`/`setAutofill` → значение в defaults и файлы в `extensionFolder`.
- `changePassword` → `onSession` с `revision + 1`.

**`LoginViewModelTests`**
- `init`: пусто и `!alreadyInited` → `isFirstRun`, Keychain сброшен (положить v1-соль заранее — пропала); есть живой шифротекст → Keychain **не** сброшен; v1 → `isLegacyVault`; v2 → `alreadyInited` выставлен.
- `availableBiometricAuth` из `StubBiometrics.biometryType` (`.faceID` → "FaceID"/как в extension; `.none` → пусто).
- `isDisableLoginButton`: пустой пароль; первый запуск с несовпадением; слабый; валидный; `isUnlocking`.
- `loginButtonAction`, первый запуск, облако вкл. → `app.phase == .unlocked`, флаги `storageLocalKeychainEnable`/`cloudSync`/`alreadyInited`, `cloud.claimCount == 1`, поля очищены.
- Неверный пароль на v2 → `errorDiscription?.error == .passwordIncorrect`, `isUnlocking == false`.
- `alreadyInited` без заголовка → `.needsRecovery`.
- Первый запуск: в фейке заголовок → `showCloudLoadedAlert == true`; `restoreCloudData` → заголовок в storage, `isFirstRun == false`, `cloudSync == true`; с `PublicEncryptData` вместо заголовка → v1 в Keychain, `isLegacyVault`.
- `disableCloud` → оба флага false.
- `tryBiometricAuth`: stub success → разблокировано; `keyNotSaved` → ошибка `.keyNotSaved`; `needsPassword` → `isLegacyVault`; при `isFirstRun`/`isLegacyVault` stub не вызывается (`calls == 0`).
- `importHandler(true)` → `isFirstRun == false`.

**`ImportViewModelTests`** (данные — `BackupWriter.seal` и golden-файлы из `Fixtures/`)
- Merge: в хранилище 1 аккаунт, бэкап с ним же и новым → `alertObject.isSuccessful`, в сообщении «1» добавлен и «Skipped 1»; `codes` содержит оба.
- Merge при заблокированном app → ошибка формата.
- Онбординг (не merge): `importData` с паролем бэкапа → `app.phase == .unlocked`, аккаунты есть, `alreadyInited`, `storageLocalKeychainEnable == isEnableLocalKeyChain`.
- Legacy MD5 (`legacy_codes.o2fa`) → сообщение содержит строку про MD5.
- Неверный пароль → `TransferError.wrongPassword`; мусор → `.wrongFormat`.
- `fileImportHandler(.failure(err))` → алерт с текстом ошибки; `.success(tempFileURL)` (после фикса из 1.6) — импорт проходит.

**`ExportViewModelTests`**
- Заблокировано (`app.settings == nil`) → ничего, `isExporting == false`.
- Неверный пароль → `exportResult` с `.wrongPassword`.
- Верный (`realSession`) → `encryptedFile != nil`, `showExportView`, после `exportHandler(.success)` — успех, `passwordEntered == ""`.
- `exportHandler(.failure)` → алерт с текстом ошибки.

**`AppModelTests`**
- `init`: пусто → `.onboarding`; `alreadyInited` → `.locked`; есть заголовок → `.locked`.
- `unlock` → `.unlocked`, `editor`/`settings` не `nil`, `codes` заполнены, `codes.isActive`.
- `lock()` → `.locked`, `codes.codes` пуст, `editor == nil`, `settings == nil`.
- `unlockWithBiometrics` (stub + ключ в in-memory Keychain).
- `noteScenePhase(.inactive)` → `codes.isActive == false`, коды стёрты; `.active` до таймаута → коды вернулись (`waitUntil`).
- `.background`, `clock.advance(timeout + 1)`, `.active`, биометрия выключена → `.locked`; включена и stub success → остаётся `.unlocked`.
- `importAccounts` при блокировке → `.locked`; дубликаты пропускаются.
- При открытии сессии фейк отдаёт более новый заголовок с тем же DEK (облако вкл.) → `settings` работает с новым заголовком (проверить через `changePassword` revision или через storage).
- `publishExtensions`: `widgetNames = true` → файл виджета в `extensionFolder`.
- Таймер: с `ManualClock` `clock.advance(30)` → код меняется (`waitUntil`, таймаут 1 c).

**`CopyCodeIntentTests`**
- `AccountReader.code(named:)` находит по подстроке имени и издателя (без учёта регистра); не найдено → `nil`; stub failure → ошибка.

---

## Фаза 3. UI-тесты (локально, схема `open2faUITests`)

### 3.1 Режим запуска `-uiTesting`

Файл: `open2fa/App/Dependencies.swift` (всё под `#if DEBUG`).

`struct UITestLaunch` — разбирает `ProcessInfo.processInfo.arguments`/`environment`:

| Аргумент | Значение |
|---|---|
| `-uiTesting` | включает режим |
| `-uiSeedPassword <pwd>` | создать vault с этим паролем, фаза `.locked` |
| `UITEST_ACCOUNTS` (env) | JSON `[{"name","issuer","secret","type":"totp|hotp","counter","favorite","tags"}]` для сидинга |
| `-uiBroken <n>` | добавить n нерасшифровываемых записей |
| `-uiBiometrics none|success|failure` | `StubBiometrics` |
| `-uiCloud off|empty|sameVault|foreignVault|offline` | `InMemoryCloudGateway`; `sameVault` — заголовок того же vault; `foreignVault` — другой DEK; `offline` — `accountStatus = .couldNotDetermine` + `error` |
| `-uiLockTimeout <sec>` | значение `lockTimeout` |
| `-uiDefaults k=v,...` | Bool-флаги (`alreadyInited`, `cloudSync`, `hideCodesUntilTap`, …) |

`Dependencies.uiTest(_ launch:)` — in-memory store/Keychain, фейки, временная `extensionFolder`, `syncingEnabled: false`.

`SceneDelegate`: если `UITestLaunch.isActive` —
1. `UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)`, затем применить `-uiDefaults`/`-uiLockTimeout`.
2. `UIView.setAnimationsEnabled(false)`.
3. Временный пустой `rootViewController`, затем `Task { await UITestLaunch.seed(deps) }` (создать vault через `vault.unlock(password:saveKey:enforcePolicy:false)`, добавить аккаунты через `AccountRepository`, `alreadyInited = true`), затем `RootView(app: AppModel(dependencies: deps))`. При `-uiBiometrics success|failure` сидировать с `saveKey: true` и `storageLocalKeychainEnable = true`, иначе `LoginViewModel` не покажет биометрию.
`AppDelegate`: при `-uiTesting` не трогать `Dependencies.live` и не регистрироваться на push.
`AddCodeView.startup()`: при `-uiTesting` сканер не открывать.

Проверка: `xcrun simctl launch booted <bundle id> -uiTesting -uiSeedPassword "correct horse battery"` показывает экран входа; пароль открывает сидированные аккаунты.

### 3.2 accessibilityIdentifier

Добавить в вью строками ниже. Контракт дублируется в `open2faUITests/Support/A11y.swift` (UI-тесты не импортируют модуль приложения).

| ID | Элемент |
|---|---|
| `login.password` | первый `SecureField` (создание) / поле в `SecureEntryView` (вход) |
| `login.confirm` | «Re-enter password» |
| `login.submit` | кнопка Create/Unlock |
| `login.policyHint` | текст причины отклонения пароля |
| `login.biometricToggle`, `login.cloudToggle` | тумблеры |
| `login.import` | NavigationLink «Import» |
| `login.biometricRetry` | кнопка биометрии в `SecureEntryView` |
| `cloudImport.restore`, `cloudImport.delete`, `cloudImport.disable` | кнопки `CloudImportView` |
| `list.add`, `list.preferences` | тулбар `ContentView` |
| `list.empty` | текст пустого списка |
| `list.undecryptableBanner`, `list.backupBanner`, `list.backupDismiss` | баннеры |
| `row.<issuer>.<name>` | `CodeRow` (контейнер) |
| `code.<issuer>.<name>` | `CodePreview` |
| `menu.copy`, `menu.next`, `menu.favorite`, `menu.edit`, `menu.delete` | пункты контекстного меню |
| `add.name`, `add.issuer`, `add.secret`, `add.type`, `add.digits`, `add.period`, `add.algorithm`, `add.counter`, `add.steam`, `add.save`, `add.paste` | `AddCodeView` |
| `edit.name`, `edit.issuer`, `edit.tags`, `edit.save`, `edit.delete`, `edit.showSecret` | `EditCodeView` |
| `prefs.export`, `prefs.import`, `prefs.biometric`, `prefs.changePassword`, `prefs.sync`, `prefs.deleteCloud`, `prefs.syncStatus`, `prefs.hideCodes`, `prefs.widgetNames`, `prefs.autofill`, `prefs.timeout`, `prefs.credits` | `PreferencesForm` |
| `changePassword.current`, `.new`, `.confirm`, `.submit` | `ChangePasswordView` |
| `export.password`, `export.submit` | `ExportView` |
| `import.password`, `import.biometric`, `import.submit` | `ImportView` |
| `auth.password`, `auth.unlock`, `auth.close` | `AuthView` |
| `timeout.<seconds>` | строки `TimeoutSettingsView` |

Для `CodePreview` уже есть `accessibilityElement(children: .ignore)` с label/value — `accessibilityIdentifier` ставить на тот же элемент.

### 3.3 Структура и сценарии

`open2faUITests/Support/`:
- `Launch.swift`: `func launchApp(seedPassword: String? = nil, accounts: [SeedAccount] = [], biometrics: …, cloud: …, lockTimeout: Double? = nil, defaults: [String: Bool] = [:]) -> XCUIApplication`.
- Page objects: `LoginScreen`, `CodesListScreen`, `AddAccountScreen`, `EditAccountScreen`, `PreferencesScreen`, `ChangePasswordScreen`, `ExportScreen`. Методы возвращают следующий экран; ожидания — `waitForExistence(timeout: 10)` (PBKDF2).
- `XCTestCase` расширение: `typeSecure(_:into:)` (tap + `typeText`), `dismissAlert(button:)`.
- В симуляторе выключить I/O → Keyboard → Connect Hardware Keyboard (иначе `typeText` в `SecureField` нестабилен) — записать в README тестов.

Сценарии (каждый — отдельный тест, `continueAfterFailure = false`):

- **U1 Онбординг.** Свежий запуск → Create неактивна; ввод `"short"` → виден `login.policyHint`; валидный пароль + другой повтор → неактивна; совпадающие → Create → `list.empty`.
- **U2 Вход паролем.** Сидированный vault с 2 аккаунтами → неверный пароль → алерт Error → Retry → верный → две строки `row.*`, код вида `^\d{3} \d{3}$`.
- **U3 Биометрия.** `-uiBiometrics success` + ключ сохранён → список без ввода пароля. `failure` → остаётся вход, `login.biometricRetry` виден.
- **U4 Добавление вручную.** Add → имя/издатель/секрет → Save → строка появилась. Пустое имя → алерт «Name cannot be empty». Секрет `"!!!"` → алерт «Incorrect secret».
- **U5 HOTP.** Add, Type = HOTP → появилось `add.counter`; сохранить; long press строки → `menu.next` → код изменился.
- **U6 Поиск.** 3 аккаунта → поиск по издателю → одна строка; по тегу → строка с тегом; несуществующее → «No Results».
- **U7 Избранное и удаление.** Контекстное меню → Favorite → строка первая, есть звезда. Delete → Cancel → осталась; Delete → Delete → исчезла.
- **U8 Редактирование.** Edit → новое имя, теги `"work, mail"` → Save → имя в списке, поиск по `mail` находит. Delete в тулбаре → подтверждение → строки нет.
- **U9 Копирование.** Тап по коду → «Copied!» появляется и исчезает.
- **U10 Скрытие кодов.** Preferences → Hide codes → назад → код `••••••`; тап → цифры.
- **U11 Таймаут сессии.** `-uiLockTimeout 0` → разблокировать → Home (`XCUIDevice.shared.press(.home)`) → `app.activate()` → экран входа. `-uiLockTimeout 60` → то же → список на месте.
- **U12 Смена пароля.** Неверный текущий → алерт; валидная смена → экран закрылся → `-uiLockTimeout 0`, Home/activate → старый пароль не подходит, новый подходит.
- **U13 Экспорт.** Неверный пароль → алерт Error; верный → появился системный экспортёр (проверить, что приложение ушло из foreground или виден лист документа) → отмена. Содержимое файла проверяется unit-тестами.
- **U14 iCloud при онбординге.** `-uiCloud sameVault` при свежем запуске → лист `CloudImportView` → Restore → поле входа → пароль сидированного заголовка → список.
- **U15 iCloud в настройках.** Разблокировано, `-uiCloud foreignVault` → тумблер Sync → алерт «iCloud already has a vault» **без** «Merge with iCloud» → Cancel → тумблер выключен. `sameVault` → кнопка Merge есть.
- **U16 Баннеры.** `-uiBroken 1` → `list.undecryptableBanner`; `-uiDefaults alreadyInited=true,cloudSync=false` без бэкапа → `list.backupBanner` → Dismiss → баннер исчез.

Не покрываем UI-тестами (системный UI, нестабильно; логика — в unit): выбор файла в Files для импорта, камера/сканер QR, «Paste from clipboard» (системный запрос «Allow Paste»), меню Mac Catalyst (⌘N/⌘F/⌘L), AutoFill-расширение, CloudKit по сети.

---

## Фаза 4. CI

`.github/workflows/ci.yml`:
- Пакет: `swift test --package-path Packages/Open2FACore --enable-code-coverage`, затем вывести отчёт: `xcrun llvm-cov report "$(swift build --package-path Packages/Open2FACore --show-bin-path)/Open2FACorePackageTests.xctest/Contents/MacOS/Open2FACorePackageTests" -instr-profile "$(swift build --package-path Packages/Open2FACore --show-bin-path)/codecov/default.profdata" -ignore-filename-regex='(Tests|\.build)/'`.
- Приложение: к `xcodebuild ... test` добавить `-enableCodeCoverage YES -resultBundlePath TestResults.xcresult`, затем `xcrun xccov view --report --only-targets TestResults.xcresult`.
- `actions/upload-artifact` для `TestResults.xcresult` (if: always()).
- Порога нет. UI-тесты в CI не запускаются.

## Фаза 5. Документация

- `docs/ai/conventions.md`: раздел «Тесты» — фейки в `Dependencies`, `AppTestCase`, `waitUntil`, запрет на `UserDefaults.standard`/реальный Keychain/CloudKit в тестах, `-uiTesting` аргументы, команды запуска, ручной шаг с Hardware Keyboard.
- `docs/ai/components.md`: добавить `CloudGateway`, `BiometricAuthenticating`, `SyncMerge`, `UITestLaunch`; убрать устаревшие `Core2FA_ViewModel`, `StorageService`, `SessionController` (их нет в коде).

## Замечено при изучении (не тесты, решить владельцу)

- `ForeignBackup` (Aegis/2FAS/…) нигде не вызывается из UI — только тесты. `AppModel.pendingImportURL` записывается в `RootView`, но нигде не читается: открытие `.o2fa` из Files ничего не делает.
- `ImportViewModel.fileImportHandler` отклоняет URL без security scope (`readFailed`) — правка в 1.6.

## Definition of done

- `swift test` и `xcodebuild ... test` (схема `open2fa`) зелёные локально и в CI; отчёт покрытия печатается.
- Схема `open2faUITests` зелёная локально на iPhone 16 (iOS 18+) три прогона подряд.
- `grep -rn "UserDefaults.standard" open2fa` — только в `UserDefaultsService` и `UITestLaunch`; `grep -rn "CloudKitService\." open2fa` — только в `LiveCloudGateway`.
- Ни один тест не использует `Task.sleep` вне `waitUntil`.

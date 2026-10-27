---
name: open2fa improvement roadmap (актуализированный)
overview: "Актуализированная версия IMPROVEMENT_PLAN.md по состоянию dev @ 0cafd18 (2026-10-27). Crypto v2 (DEK/KEK), биометрия под SecAccessControl, PBKDF2 600k, авто-лок на Mac, парсер otpauth, поиск и тесты уже сделаны. Остались: хотфиксы (iCloud-синк, HOTP, краши, Info.plist), инфраструктура (CI, golden-тесты), разбиение Core2FA_ViewModel + DI, уход с Realm/IceCream на CKSyncEngine, функции и расширения платформы. Заменяет open2fa_architecture_refactor_4c3878fa.plan.md."
todos:
  - id: p0-cloud-disable
    content: 0.1 Выключение синка на устройстве не должно удалять данные из iCloud (A8)
    status: completed
  - id: p0-hotp-visibility
    content: "0.2 HOTP-аккаунты (legacy-импорт) не должны пропадать из списка: строка-заглушка с возможностью удалить"
    status: completed
  - id: p0-undecryptable-warning
    content: 0.3 Считать нерасшифрованные записи в updateAccounts и показывать предупреждение вместо тихого compactMap
    status: completed
  - id: p0-crash-safety
    content: "0.4 Убрать оставшиеся force unwrap/cast: as! AppDelegate (3), UTType(...)! (3), ExportServiceView QR, error! в AddCodeView"
    status: completed
  - id: p0-infoplist-uttype
    content: "0.5 Info.plist: arm64 вместо armv7, убрать fetch и лишние ключи, задекларировать UTType .o2fa"
    status: completed
  - id: p0-gauth-import
    content: "0.6 Импорт otpauth-migration: сохранять digits/algorithm, работать на Mac (вставка из буфера), не считать пропущенные HOTP успешными"
    status: completed
  - id: p1-repo-hygiene
    content: "1.1 Порядок в репозитории: .travis.yml, tmp_core2fa.swift, String+Localize, _debugPrint, print, тяжёлые бинарники"
    status: completed
  - id: p1-ci
    content: "1.2 GitHub Actions: build + test на iOS Simulator с флагом -Wno-invalid-specialization"
    status: completed
  - id: p1-golden-tests
    content: "1.3 Golden-фикстуры: .o2fa v7/v8, legacy CodesFile, v1-хранилище; тесты на их чтение"
    status: completed
  - id: p1-lint-swift6
    content: 1.4 SwiftLint (force_* как ошибки), тестовый таргет на Swift 6, KeychainAccess на 4.2.2
    status: completed
  - id: p1-security-md
    content: 1.5 Публичный SECURITY.md (EN) на основе docs/ai/security.md + спецификация .o2fa v8
    status: completed
  - id: p2-account-repository
    content: "2.1 AccountRepository: крипто-маппинг из моделей в репозиторий, расшифровка вне main thread"
    status: completed
  - id: p2-sync-coordinator
    content: "2.2 SyncCoordinator: единственный владелец SyncEngine, убрать UIApplication.shared.delegate из VM (5 мест)"
    status: completed
  - id: p2-split-core
    content: "2.3 Разделить Core2FA_ViewModel: AppModel (state machine) + LockController (scenePhase) + CodesListModel"
    status: completed
  - id: p2-di
    content: 2.4 Dependencies (.live/.preview/.test) вместо синглтонов и static VaultService.keychain/storage
    status: completed
  - id: p2-navigation-ui
    content: 2.5 Убрать оставшиеся NavigationView, общий SecureEntryView для LoginView/AuthView
    status: completed
  - id: p2-errors-l10n
    content: 2.6 Типизированные ошибки во VM вместо String?/AlertType.rawValue, переход на String Catalog
    status: completed
  - id: p3-core-package
    content: "3.1 (опц.) Локальный SPM-пакет Open2FACore: OTP на CryptoKit.HMAC (удалить SwiftOTP), OTPAuthURL, форматы файлов"
    status: pending
  - id: p4-cksyncengine
    content: 4.1 Синк на CKSyncEngine вместо IceCream с сохранением схемы CloudKit
    status: completed
  - id: p4-drop-realm
    content: 4.2 Уход с Realm (SwiftData) с одноразовой миграцией. Realm остаётся только чтобы прочитать старый файл.
    status: completed
  - id: p5-features-p1
    content: "5.1 Функции P1: сортировка/избранное, HOTP, ручной ввод digits/period/algorithm, импорт в открытое хранилище, открытие .o2fa, следующий код"
    status: completed
  - id: p5-features-p2
    content: "5.2 Функции P2/P3: импорт из Aegis/2FAS/Raivo/Ente/Bitwarden, иконки, теги, a11y, напоминание о бэкапе, Steam, скрытие кодов"
    status: completed
  - id: p6-extensions
    content: "6. Расширения: AutoFill OTP (регистрация личностей iOS 18), виджет (снимок имён по согласию), App Intents. Watch — модель угроз. Отдельные таргеты виджета и Credential Provider ещё не встроены в бандл."
    status: completed
isProject: false
---

# Open2FA — актуализированный план улучшений

> Источник: [IMPROVEMENT_PLAN.md](IMPROVEMENT_PLAN.md). Его писали по коду `b0d9199`, до коммитов `ff364ae` (Global migration), `a5566ff` (envelope encryption) и `fa70cb7` (RootView, таймер, Mac). Этот файл сверяет тот план с `dev @ 0cafd18`: сделанное вынесено в раздел «Уже сделано», остальное разбито на задачи.
>
> Правила: одна задача ≈ один PR. Не совмещать в одном PR изменение формата хранения и UI-рефакторинг. Перед правкой читать [docs/ai/](docs/ai/index.md): там текущие архитектура, соглашения и модель угроз. Новые решения сразу дописывать туда.

## 0. Контекст для агента

- TOTP-аутентификатор на SwiftUI для iOS/iPadOS 17+ и Mac Catalyst. Один app-таргет `open2fa` (Swift 6) и тестовый `open2faTests` (Swift 5, хост — само приложение).
- Хранилище: Realm 10.49 (schemaVersion 2) + IceCream (форк `leoz/IceCream`) для синка `AccountObject` с CloudKit.
- Крипто v2: записи шифруются случайным DEK (CryptoKit AES-GCM, AAD = id записи). Пароль → PBKDF2-SHA256 600k → KEK, который оборачивает DEK. `VaultHeader` лежит в Realm (`VaultHeaderObject`) и в одной CloudKit-записи с фиксированным `recordName`. Биометрия хранит DEK под `.biometryCurrentSet`.
- Ключевые файлы:
  - [VaultService.swift](open2fa/Services/VaultService.swift) — create, unlock, миграция v1→v2, смена пароля, бэкап.
  - [Core2FA_ViewModel.swift](open2fa/ViewModels/Core2FA_ViewModel.swift) — сессия, CRUD, таймер, lock (~350 строк, всё ещё god object).
  - [RootView.swift](open2fa/Views/RootView.swift) — `SessionController`, переключение логин ↔ главный экран.
  - [LoginViewModel.swift](open2fa/ViewModels/LoginViewModel.swift), [PreferencesViewModel.swift](open2fa/ViewModels/PreferencesViewModel.swift), [ImportViewModel.swift](open2fa/ViewModels/ImportViewModel.swift), [ExportViewModel.swift](open2fa/ViewModels/ExportViewModel.swift).
- Сборка (Realm под Xcode 26 требует флаг):

```bash
xcodebuild -project open2fa.xcodeproj -scheme open2fa \
  -destination 'platform=iOS Simulator,name=iPhone 16' \
  OTHER_CFLAGS=-Wno-invalid-specialization OTHER_CPLUSPLUSFLAGS=-Wno-invalid-specialization \
  build test
```

### Инварианты (не ломать)

1. Существующие записи Realm и CloudKit, файлы `.o2fa` (v7, v8) и legacy `CodesFile_legacy` должны читаться. Любое изменение формата — через версию, миграцию и golden-тест.
2. Схему CloudKit (`AccountObjectsZone`, recordType `AccountObject`, поля `iv`, `account_data`, `isDeleted`, `cipherVersion`; запись `VaultHeader`) менять только через `minReaderVersion` и выпуск в два этапа.
3. Никаких сетевых запросов, кроме CloudKit. Никакой аналитики.
4. Секреты, ключи и пароли не попадают в логи, URL, UserDefaults и незашифрованные файлы.
5. Нет заголовка, но есть `alreadyInited` или шифротекст → `needsRecovery`, новый vault не создавать ([conventions.md](docs/ai/conventions.md)).

---

## 1. Уже сделано (сверка с аудитом IMPROVEMENT_PLAN.md)

| # | Проблема из аудита | Статус | Где |
|---|---|---|---|
| A1 | Потеря данных при переносе устройства | ✅ заголовок в Realm (попадает в бэкап), `needsRecovery` вместо создания нового vault. Остаток — задача 0.3 | `VaultService.unlock`, `StorageService.vaultHeader` |
| A2 | Face ID только в UI | ✅ DEK под `.biometryCurrentSet`, чтение через оценённый `LAContext` | `KeychainService`, `BiometricAuthService` |
| A3 | Слабый KDF | ✅ PBKDF2 600k, соль 16 байт из `SecRandomCopyBytes` | `CryptoService`, `VaultService.iterations` |
| A4 | Экспорт удалённых аккаунтов | ✅ фильтр `!isDeleted`, проверка полноты | `Core2FA_ViewModel.exportBackup` |
| A5 | Нет авто-лока на Mac | ✅ таймаут при потере фокуса, ⌘L, shield при сворачивании | `Core2FA_ViewModel.tick`, `SceneDelegate` |
| A6 | `onReceive` без точки | ✅ `RootView`/`SessionController` | `RootView.swift` |
| A7 | Буфер обмена | ✅ `SensitivePasteboard`: `localOnly` + TTL | `CodePreview.swift` |
| A8 | Выключение синка стирает iCloud | ❌ **не сделано** → 0.1 | `PreferencesViewModel.disableCloud` |
| A9 | Дубликаты `PublicEncryptData` | ✅ для v2: одна запись `VaultHeader` с фиксированным ID и `ifServerRecordUnchanged` | `CloudKitService` |
| A10 | Нет algorithm/digits/period | ✅ поля в `AccountData`, парсер на `URLComponents`. HOTP — 0.2 и 5.1 | `AccountData`, `OTPAuthURL` |
| A11 | Возможные краши | ⚠️ частично: `try!` и `fatalError` убраны, группировка цифр исправлена. Остаток → 0.4 | |
| A12 | Retain cycles, ключ в памяти | ✅ `free()` инвалидирует таймер и Realm-токен, `wipeSession` | `Core2FA_ViewModel.free` |
| A13 | God object | ⚠️ крипта вынесена в `VaultService`, остальное → 2.1–2.4 | |
| A14 | Синглтоны, `as! AppDelegate` | ❌ → 2.2, 2.4 | |
| A15 | Навигация | ⚠️ `RootView` + `NavigationStack` в Login/Content. Остаток → 2.5 | |
| A16 | Таймер | ✅ от настенных часов, `TimelineView` в кольце. Расшифровка на main → 2.1 | |
| A17 | Зависимости | ❌ → 1.4, 3.1, 4.x | `Package.resolved` |
| A18 | Тесты и CI | ⚠️ 21 тест (vault, миграция, бэкап, RFC 6238, URI, QR), `xcuserdata` убран. Нет CI и golden-файлов → 1.2, 1.3 | `open2faTests/` |
| A19 | Ошибки как строки | ⚠️ `VaultUnlockError` типизирован, VM — нет → 2.6 | |
| A20 | Info.plist и UTType | ❌ → 0.5 | `Info.plist`, `O2FADocument.swift` |

Из фаз IMPROVEMENT_PLAN.md также сделаны:
- **Фаза 4 (Crypto v2) целиком:** KEK/DEK, AAD, биометрия, миграция v1→v2, смена пароля, бэкап v8.
- **3.1** iOS 17; **3.6** таймер; **6.1** поиск; **6.7** QR из картинки и вставка из буфера; **6.15** shield при записи экрана; haptic при копировании.

> ⚠️ Отступление от инварианта «выпуск в два этапа»: v2 пишется сразу. Старые клиенты не прочитают v2-записи и покажут пустой список. Перед релизом решить (§7): добавить в release notes требование обновить все устройства или сначала выпустить «читающую» версию.

---

## 2. Фаза 0 — хотфиксы (без рефакторинга)

### 0.1 iCloud: не удалять данные всех устройств (A8)
**Сейчас:** [PreferencesViewModel.swift](open2fa/ViewModels/PreferencesViewModel.swift) `disableCloud()` обнуляет `syncEngine`, затем вызывает `CloudKitService.deleteAllAccounts()` и `deleteAllVaultMetadata()`, то есть стирает данные и у остальных устройств.

Шаги:
1. Разделить действия в `PreferencesView`:
   - тумблер «Синхронизация на этом устройстве»: выключение только останавливает `SyncEngine` и пишет `cloudSync = false`;
   - отдельная destructive-кнопка «Удалить данные из iCloud» с подтверждением и текстом «данные пропадут на всех устройствах».
2. Повторное включение при `isCloudAlreadyUsed`: показывать выбор «Объединить с iCloud» (pull + push) или «Заменить данные в iCloud». Сейчас вариант только один — удалить и залить заново (`deleteFromCloudAndEnableSync`).
3. При объединении сверять заголовок: `CloudKitService.fetchVaultHeader()` должен оборачивать тот же DEK (`header.dekMatches(session.dek)`). Иначе это другой vault — объединять нельзя, предложить только замену.
4. Ошибки удаления не глотать через `try?`: показывать alert.

**DoD:** выключение синка на A не трогает данные на B; удаление из iCloud — только явной кнопкой с подтверждением; при объединении заголовки разных vault не смешиваются.

### 0.2 HOTP-аккаунты не должны пропадать (A10, временно)
**Сейчас:** `AccountData.code(at:)` возвращает `nil` для `.HOTP`, и `getOTPList()` отбрасывает такие записи через `compactMap`. HOTP-аккаунты из legacy-импорта (`AccountData.init?(_: CoreOpen2FA_AccountData)` сохраняет `type`) невидимы, и удалить их нельзя.

Шаги:
1. `AccountCurrentCode.currentCode` сделать опциональным (или добавить состояние `.unsupported`). Строить строки для всех аккаунтов.
2. В `CodePreview` для unsupported показывать «HOTP пока не поддерживается» вместо кода; копирование отключить; оставить контекстное меню (Edit/Delete/Export).
3. Тест: legacy-файл с HOTP → аккаунт есть в `codes`, кода нет.

**DoD:** все расшифрованные аккаунты видны в списке и удаляемы.

### 0.3 Предупреждение о нерасшифрованных записях (остаток A1)
**Сейчас:** `Core2FA_ViewModel.updateAccounts()` молча отбрасывает записи, которые не расшифровались (`compactMap`).

Шаги:
1. Считать `failed = live.count - decrypted.count` (live = `!isDeleted && account_data?.isEmpty == false`).
2. Публиковать `@Published var undecryptableCount` и показывать в `ContentView` баннер «N записей не удалось открыть. Возможно, они созданы другим vault или более новой версией приложения».
3. Такие записи не удалять и не перезаписывать автоматически.

**DoD:** запись с повреждённым шифротекстом в in-memory Realm даёт `undecryptableCount == 1` (unit-тест).

### 0.4 Оставшиеся force unwrap и force cast (A11)
| Место | Исправление |
|---|---|
| `LoginViewModel.restoreCloudData`, `PreferencesViewModel.disableCloud/enableCloud` — `as! AppDelegate` | временно `as?`; полностью убрать в 2.2 |
| `O2FADocument.readableContentTypes`, `ExportView`, `ImportView` — `UTType(filenameExtension: "o2fa")!` | общая константа `UTType.o2fa` (после 0.5 — `UTType(exportedAs:)`) |
| `ExportServiceView.getQRCode` — `data(using:)!`, `qrEncoder!.outputImage!`, `context!`, `UIGraphicsGetImageFromCurrentImageContext()!` | вынести генерацию в `QRImageEncoder` (рядом с `QRImageDecoder`) на `CIFilter.qrCodeGenerator()` + `CIContext.createCGImage`, вернуть `UIImage?` и показать ошибку при `nil` |
| `AddCodeView.save` — `error!` | `if let error` |
| `ExportServiceView_Previews` — `codes.first!` | `if let` |

**DoD:** `grep -rnE "try!|fatalError|as! |\)!|\.first!" open2fa --include='*.swift'` пуст, кроме мест с поясняющим комментарием.

### 0.5 Info.plist и тип файла (A20)
1. `UIRequiredDeviceCapabilities`: `armv7` → `arm64`.
2. `UIBackgroundModes`: удалить `fetch` (остаётся `remote-notification` для CloudKit).
3. Удалить `NSDocumentsFolderUsageDescription`, `NSFileProviderDomainUsageDescription`, `NSFileProviderPresenceUsageDescription`, если сборка под Mac без них не ломается (проверить экспорт и импорт на Mac).
4. Добавить `UTExportedTypeDeclarations` (`com.vladvrublevsky.open2fa.vault`, расширение `o2fa`, conforms to `public.data`, `public.content`) и `CFBundleDocumentTypes` (role Viewer, `LSHandlerRank = Owner`), `LSSupportsOpeningDocumentsInPlace = NO`.
5. В коде: `extension UTType { static let o2fa = UTType(exportedAs: "com.vladvrublevsky.open2fa.vault") }`.

**DoD:** `.o2fa` из Files или AirDrop предлагает Open2FA (обработка открытия — 5.1); экспорт и импорт работают на iOS и Mac.

### 0.6 Импорт `otpauth-migration://`
**Сейчас:** `Core2FA_ViewModel.importFromGAuth` вызывает `addAccount` без digits и algorithm, считает импортированными и неудачные `addAccount`, пропускает HOTP без сообщения. На Mac ветка закрыта `#if os(iOS) && !targetEnvironment(macCatalyst)`, поэтому вставка migration-ссылки из буфера молча ничего не делает.

Шаги:
1. ⚠️ Проверить, какие поля отдаёт `GAuthDecrypt` 2.0.0 (algorithm, digits). Если отдаёт — передавать их в `addAccount`.
2. Считать `count` только по успешным `addAccount`; вернуть `(imported, skippedHOTP, failed)` и показать это в alert.
3. Убрать `#if` вокруг ветки migration в `AddCodeView.handleCode`: импорт зависит только от `GAuthDecrypt`, не от камеры.
4. Ошибки парсинга `OTPAuthURL` показывать пользователю (сейчас только `_debugPrint`).

**DoD:** тест на `GAuthDecrypt`-фикстуре с SHA256/8 цифр/HOTP; на Mac вставка migration-ссылки импортирует аккаунты.

---

## 3. Фаза 1 — инфраструктура

### 1.1 Порядок в репозитории
- Удалить `.travis.yml` (Xcode 12, iOS 14).
- `Models/tmp_core2fa.swift` → `Models/LegacyCodesFile.swift`; туда же перенести `CodesFile_legacy` из `O2FADocument.swift`.
- Удалить `Extensions/String+Localize.swift`: `.localize(` нигде не используется.
- `_debugPrint` перенести из `LoginView.swift` в `Extensions/Debug.swift`; `print(...)` в `AddCodeView` заменить на `_debugPrint`.
- Удалить неиспользуемые `CloudKitService.createZone/deleteZone` (помечены «Not used rn») и `ExportViewModel.AlertType.noSalt/noIV/noKVC`.
- По желанию: `screenshots/*.gif` и `*.psd` (~13 МБ) — в Git LFS или Releases.

### 1.2 CI на GitHub Actions
- `.github/workflows/ci.yml`: `macos-15` (или новее), актуальный Xcode, кэш `~/Library/Developer/Xcode/DerivedData/**/SourcePackages`.
- Шаг: команда сборки из §0 с `-Wno-invalid-specialization` и `CODE_SIGNING_ALLOWED=NO`.
- Тесты не должны требовать iCloud или подписи (сейчас это обеспечивает проверка `XCTestConfigurationFilePath` в `SceneDelegate`).
- **DoD:** CI зелёный на PR в `dev` и `master`.

### 1.3 Golden-фикстуры
- `open2faTests/Fixtures/`:
  - `backup_v7.o2fa` — формат с `publicEncryptData` (если нет старой сборки — сгенерировать тестом по коду `ImportViewModel.decryptFile`, ветка 7.0.0, и заморозить);
  - `backup_v8.o2fa` — текущий `sealBackup`;
  - `legacy_codes.o2fa` — `CodesFile_legacy` (AES-CBC, md5) с TOTP и HOTP;
  - v1-хранилище: Realm-записи `cipherVersion = 1` + материал Keychain (salt/IV/KVC) в JSON.
- Тесты: каждый файл расшифровывается известным паролем в ожидаемый список; неверный пароль → ошибка.
- Для этого вынести расшифровку из `ImportViewModel` в чистый `BackupReader` (статические функции без UI).
- **DoD:** golden-тесты зелёные и запускаются в CI. Это страховка перед фазами 2–4.

### 1.4 Линтинг, Swift 6, зависимости
- SwiftLint: `force_unwrapping`, `force_try`, `force_cast` — error. Исключить `Tests` и `Previews`.
- Тестовый таргет: `SWIFT_VERSION` 5.0 → 6.0 (app-таргет уже на 6.0).
- KeychainAccess: зафиксировать версию `4.2.2` вместо ревизии из `master`.
- Realm и IceCream не обновлять до фазы 4, только поддерживать сборку.

### 1.5 SECURITY.md
- Корневой `SECURITY.md` на английском для внешних читателей: модель угроз, схема DEK/KEK, где лежат ключи, формат `.o2fa` v8 (поля `exportKDF`, `iv`, `accounts`, AAD `open2fa.backup.v8`), чтение legacy-форматов, контакт для responsible disclosure.
- Источник — [docs/ai/security.md](docs/ai/security.md) и [docs/ai/architecture.md](docs/ai/architecture.md).

---

## 4. Фаза 2 — архитектура приложения

Целевая схема:

```mermaid
flowchart TD
  subgraph App
    AppModel["AppModel: onboarding / locked / unlocked"]
    Lock[LockController]
    Deps[Dependencies]
  end
  subgraph Features
    Codes[CodesListModel]
    Editor[AccountEditorModel]
    Settings[SettingsModel]
    Transfer[TransferService]
  end
  subgraph Data
    Vault[VaultService]
    Repo[AccountRepository]
    Sync[SyncCoordinator]
    KC[KeychainService]
    Store[StorageService / Realm]
  end
  Lock --> AppModel
  AppModel -->|VaultSession| Codes & Editor & Settings & Transfer
  Codes & Editor & Transfer --> Repo
  AppModel --> Vault
  Vault --> KC & Store
  Repo --> Store
  Sync --> Store
  Settings --> Sync
```

### 2.1 AccountRepository
- Новый `Data/AccountRepository.swift` (`@MainActor` фасад, тяжёлая работа — в actor или `Task.detached`).
- Перенести сюда `AccountObject.init(_:cm:)` и `AccountData.init?(_:cm:)`, `upgradeLegacyRecords`, `accountForExport`, выборку live-записей для экспорта (сейчас дублируется в `VaultService.migrateV1` и `exportBackup`).
- API: `accounts: AsyncStream<[AccountData]>` (или publisher), `add`, `update`, `delete(id:)`, `importAll`, `liveAccounts() async throws`, `undecryptableCount`.
- Расшифровка по Realm-нотификации — на фоне: открыть Realm в actor, передавать `[AccountObject]` как frozen-объекты или копии `(id, iv, data, cipherVersion)`.
- **DoD:** `Core2FA_ViewModel` больше не импортирует RealmSwift; тесты репозитория на in-memory Realm (CRUD, soft-delete с затиранием шифротекста, observe, апгрейд v1-записей).

### 2.2 SyncCoordinator
- Новый `Data/SyncCoordinator.swift`: единственный владелец `SyncEngine` (`start()`, `stop()`, `pull()`, `pushAll()`, `deleteRemoteData()`), а также `claimVaultHeader` при включении.
- `AppDelegate` только создаёт координатор и прокидывает remote notifications.
- Заменить все обращения `UIApplication.shared.delegate`: `Core2FA_ViewModel.syncTimer`, `LoginViewModel.loginButtonAction` и `restoreCloudData`, `PreferencesViewModel.disableCloud` и `enableCloud`.
- **DoD:** `grep -rn "shared.delegate" open2fa` пуст.

### 2.3 Разделить Core2FA_ViewModel
| Новый тип | Что забирает из Core2FA_ViewModel / SessionController |
|---|---|
| `AppModel` (`@Observable`, `@MainActor`) | `SessionController`; `enum State { onboarding, locked, unlocked(VaultSession) }`; `unlock(password:)`, `unlockWithBiometrics()`, `lock()` (затирает DEK) |
| `LockController` | `setObservers`, `willResignActive/didBecomeActive`, `checkShouldPopView`, Mac-таймаут из `tick`. Переписать на `scenePhase` + `UIScene` notifications, поведение iOS и Mac сохранить (см. «Lock» в architecture.md) |
| `CodesListModel` | `codes`, `getOTPList`, тик таймера, поиск (сейчас в `ContentView`) |
| `AccountEditorModel` | `addAccount`, `editAccount`, `importFromGAuth`, валидация (сейчас частично в `AddCodeView`) |
| `SettingsModel` | `enrollBiometricKey`, `changePassword`, `verifyPassword`, `exportBackup` + `PreferencesViewModel` |

- `RootView` делает `switch appModel.state`.
- `Core2FA_ViewModel.TestModel` заменить на `.preview`-зависимости (2.4).
- **DoD:** `Core2FA_ViewModel` удалён; поведение lock не изменилось (ручная проверка на iOS и Mac по сценариям из architecture.md); unit-тесты `LockController` на фиктивных часах.

### 2.4 Dependencies (DI)
- `struct Dependencies { vault, accounts, keychain, biometrics, sync, clipboard, clock }` в вариантах `.live`, `.preview` (in-memory Realm, `KeychainService(inMemory: true)`, тестовые аккаунты), `.test`. Передаётся через `@Environment`.
- Убрать `static var keychain/storage` из `VaultService`: сделать его `struct` или `final class` с внедряемыми зависимостями.
- `.shared` остаётся только в `Dependencies.live`.
- **DoD:** в Features и VM нет `.shared`; previews не трогают настоящий Keychain и iCloud.

### 2.5 Навигация и общие компоненты
- Удалить `NavigationView` из `AuthView`, `ExportServiceView`, sheet сканера в `AddCodeView`, `.navigationViewStyle` в `PreferencesView`. Использовать `NavigationStack` внутри sheet.
- `@Environment(\.presentationMode)` → `@Environment(\.dismiss)`.
- Общий `SecureEntryView` (поле пароля + кнопка биометрии с иконкой из `LAContext.biometryType`), который используют `LoginView` и `AuthView`.
- **DoD:** `grep -rn "NavigationView\|presentationMode" open2fa` пуст.

### 2.6 Ошибки и локализация
- Ошибки VM как enum с `LocalizedError`: `TransferError` (import/export), `AccountEditorError`; убрать `AlertType: String` и строки-ошибки из `addAccount`/`editAccount` (`"Locked"`, `"Incorrect secret"`).
- `Localizable.strings` (en, ru) → `Localizable.xcstrings`; локализовать сообщения alert-ов из VM (сейчас `"Successfully imported \(n) accounts"` не локализуется).
- **DoD:** нет хардкод-строк в alert; String Catalog без отсутствующих переводов для ru.

---

## 5. Фаза 3 — пакет Open2FACore (опционально)

Имеет смысл, если нужны быстрые `swift test` без симулятора и импорт сторонних форматов (5.2).

- `Packages/Open2FACore` (iOS 17, macCatalyst 17):
  - `OTP/` — TOTP/HOTP на `CryptoKit.HMAC` (SHA1/256/512, 6–8 цифр, period, counter); после этого удалить SwiftOTP. Тесты — RFC 6238 Appendix B и RFC 4226 Appendix D (часть уже есть в `TOTPTests`).
  - `OTPAuthURI/` — перенести `OTPAuthURL` и его тесты; добавить HOTP (`counter`).
  - `Transfer/` — `BackupReader`/`BackupWriter` (.o2fa v7/v8, legacy) и golden-тесты из 1.3.
- CryptoSwift оставить только для чтения v1 и legacy (MD5-AES-CBC).

---

## 6. Фаза 4 — хранилище и синхронизация

Зачем: Realm (Atlas Device SDK больше не развивается) уже требует `-Wno-invalid-specialization` под Xcode 26; IceCream — форк, закреплённый по ревизии.

### 4.1 CKSyncEngine вместо IceCream
- Сохранить схему CloudKit (инвариант 2): зона `AccountObjectsZone`, recordType `AccountObject`, поля `iv`, `account_data`, `isDeleted`, `cipherVersion`. Старые версии продолжат видеть данные.
- `VaultHeader` оставить отдельной записью с фиксированным ID (логика `claim`/`push` в `CloudKitService` уже есть).
- Конфликты: last-writer-wins по незашифрованному `modifiedAt` в record + tombstones (`isDeleted`).
- Состояние синка в Settings: время последнего синка, последняя ошибка, `CKAccountStatus`.
- **DoD:** два симулятора с одним Apple ID: add/edit/delete доходят в обе стороны; версия на IceCream читает записи, созданные новой.

### 4.2 Уход с Realm
- Движок: GRDB или SwiftData (решение в §7). Реализовать `AccountRepository` (2.1) на нём.
- Одноразовая миграция при запуске: копирование `AccountObject` и `VaultHeaderObject`, сверка количества, Realm-файл удаляется только после успешной записи и следующего успешного unlock.
- После миграции удалить RealmSwift, realm-core, IceCream, флаги `-Wno-invalid-specialization`.
- `FileProtectionType.completeUntilFirstUserAuthentication` для базы (фоновый синк при заблокированном устройстве); из бэкапа базу не исключать (на этом держится защита от A1).

---

## 7. Фаза 5 — функции

Порядок: 5.1 после фазы 2; HOTP — после 3.1 или с расширением `AccountData.code(at:)`.

### 5.1 P1
| Функция | Детали |
|---|---|
| Сортировка, ручной порядок (drag), избранное сверху | новые поля `sortOrder`, `isFavorite` в `AccountData` через `decodeIfPresent` с дефолтами |
| Полная поддержка HOTP | кнопка «Следующий код», `counter` сохраняется и синкается (перешифровка записи); парсер `otpauth://hotp` с `counter`; убрать заглушку из 0.2 |
| Ручной ввод digits/period/algorithm | секция «Дополнительно» в `AddCodeView` и `EditCodeView` (сейчас параметры задаются только сканированием) |
| Импорт `.o2fa` в открытое хранилище | пункт в Settings; дедупликация по `secret + issuer + name`; предпросмотр добавляемого. Сейчас `ImportView` доступен только на экране логина |
| Открытие `.o2fa` из Files/AirDrop | `onOpenURL` / `scene(_:openURLContexts:)` → экран импорта (после 0.5) |
| Показ следующего кода | когда до смены меньше 5 с — показывать следующий код мелким шрифтом |

### 5.2 P2/P3
- Импорт из Aegis, 2FAS, Raivo, Ente Auth, Bitwarden, andOTP и текстового списка `otpauth://` — парсеры в `Transfer`, тесты на файлах-примерах.
- Иконки сервисов по issuer из офлайн-набора в бандле (без сети).
- Теги и папки (`tags: [String]`).
- Accessibility: Dynamic Type, VoiceOver читает код по цифрам, Reduce Motion для кольца, контраст.
- Напоминание о бэкапе, если iCloud выключен и экспорта не было N дней.
- Steam Guard (5 символов, свой алфавит).
- Опция «скрывать коды до тапа».
- ~~Экспорт в открытом виде~~ — противоречит [conventions.md](docs/ai/conventions.md) («O2FA_Unencrypted удалён намеренно»). Только по явному решению владельца (§9).

---

## 8. Фаза 6 — расширения платформы (после фаз 2 и 4)

Все требуют App Group и общей Keychain access group; DEK доступен только через биометрию или пароль.

| Функция | Заметки |
|---|---|
| AutoFill одноразовых кодов (iOS 18+): Credential Provider Extension с `ASOneTimeCodeCredentialIdentity` | самая полезная интеграция |
| Виджет / Control | только по согласию, `.privacySensitive()`, без кодов на заблокированном экране |
| App Intents «Скопировать код для X» | только с аутентификацией |
| Apple Watch | сначала модель угроз |
| Нативный macOS-таргет с `MenuBarExtra` | альтернатива Catalyst; после оценки спроса |

---

## 9. Порядок и открытые решения

```mermaid
flowchart LR
  P0[Фаза 0 hotfix] --> P1[Фаза 1 CI + golden]
  P1 --> P2[Фаза 2 архитектура]
  P1 --> P3[Фаза 3 Core пакет, опц.]
  P2 --> P4[Фаза 4 CKSyncEngine, без Realm]
  P2 --> P5[Фаза 5 функции]
  P4 --> P6[Фаза 6 расширения]
```

| Вопрос | Варианты | Рекомендация |
|---|---|---|
| Выпуск v2 для старых клиентов | release notes «обновите все устройства» / промежуточная читающая версия | решить до релиза в App Store: v2 уже пишется сразу |
| Хранилище после Realm | GRDB / SwiftData | GRDB — больше контроля при синке через `CKSyncEngine` |
| Пакет Open2FACore | делать / оставить код в app-таргете | делать, если планируется 5.2 (сторонние форматы) |
| Экспорт в открытом виде | нет (сейчас) / с явным предупреждением | оставить «нет» |
| Mac | Catalyst / нативный | Catalyst до фазы 6 |
| KDF | PBKDF2 600k / Argon2id | решено: PBKDF2 600k ([security.md](docs/ai/security.md)) |

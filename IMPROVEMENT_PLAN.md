# Open2FA — план улучшений архитектуры и функционала

> Рабочий план для Cursor (agent mode). Выполнять по фазам сверху вниз; одна задача ≈ один PR.
> У каждой задачи есть цель, файлы, шаги и критерии готовности (**DoD**).
> Пометка ⚠️ означает, что вывод сделан по чтению кода: перед исправлением воспроизвести.

---

## 0. Контекст для агента

**Что это.** TOTP-аутентификатор для iOS/iPadOS и Mac Catalyst на SwiftUI. Около 3.4k строк Swift, один таргет, тестов нет. Минимальная версия — iOS 15.

**Стек.** SwiftUI поверх UIKit lifecycle (AppDelegate/SceneDelegate), Realm (локальное хранилище), IceCream (форк `leoz/IceCream`, синк Realm ↔ CloudKit), CryptoSwift (PBKDF2 + AES-GCM), KeychainAccess, SwiftOTP, Base32, CodeScanner, GAuthDecrypt.

**Как сейчас хранятся данные.**
- Запись `AccountObject` (Realm) = `id` + `iv` + `account_data` (AES-256-GCM от JSON `AccountData`) + `isDeleted` (soft delete для IceCream).
- Ключ = PBKDF2-SHA256(пароль, salt, 4096 итераций).
- `salt`, `kvc` (зашифрованный «пробный» `AccountData` для проверки пароля) и `iv_kvc` лежат в Keychain (`whenUnlockedThisDeviceOnly`). При включённом Face ID туда же кладётся сам ключ.
- CloudKit: записи `AccountObject` в зоне `AccountObjectsZone` (через IceCream) и запись `PublicEncryptData` (salt/kvc/iv_kvc) в default zone.
- Экспорт `.o2fa` — JSON `AccountsFileStruct` (publicEncryptData + iv + зашифрованный массив `AccountData`). Импорт также читает legacy-формат `CodesFile_legacy` (AES-CBC, ключ = md5(пароль)).

**Ключевые файлы.**
- `open2fa/ViewModels/Core2FA_ViewModel.swift` — god object: крипта, хранилище, таймер, авто-лок, синк, импорт.
- `open2fa/ViewModels/LoginViewModel.swift` — онбординг, логин, восстановление из iCloud.
- `open2fa/Services/*` — тонкие статические обёртки (Crypto, Keychain, Storage, CloudKit, Biometric, UserDefaults).

**Инварианты (не ломать).**
1. Существующие записи Realm, записи CloudKit и файлы `.o2fa`/legacy должны читаться новой версией. Любое изменение формата — через версионирование, миграцию и тест на golden-файлах.
2. На других устройствах пользователя может стоять старая версия. Новый формат записей в CloudKit вводится в два этапа: сначала релиз, который умеет **читать** новый формат, потом релиз, который начинает его **писать**.
3. Никаких сетевых запросов, кроме CloudKit. Никакой аналитики.
4. Секреты и ключи не попадают в логи (`print`), URL, UserDefaults и незашифрованные файлы.

**Сборка.**
```bash
xcodebuild -project open2fa.xcodeproj -scheme open2fa -destination 'platform=iOS Simulator,name=iPhone 16' build
```

---

## 1. Аудит: найденные проблемы

Серьёзность: 🔴 критично (потеря данных или безопасность) · 🟠 важно · 🟡 техдолг

| # | Sev | Проблема | Где |
|---|---|---|---|
| A1 | 🔴 | **Возможна тихая потеря данных при переносе на новое устройство.** salt/kvc лежат в Keychain с `ThisDeviceOnly` и не восстанавливаются из бэкапа, а Realm-файл и UserDefaults (`alreadyInited`) восстанавливаются. При логине `isKeyValid` не находит KVC, генерирует **новый** salt и KVC и принимает любой пароль. Старые записи не расшифровываются и молча отбрасываются через `compactMap`. Включённый iCloud не спасает: экран восстановления показывается только при `isFirstRun`, а он `false`, потому что `alreadyInited` пришёл из бэкапа. ⚠️ | `Core2FA_ViewModel.swift:287-358`, `KeychainService.swift:78-83`, `AccountData.swift:40-46` |
| A2 | 🔴 | **Face ID — только проверка в UI.** Ключ лежит в Keychain без `SecAccessControl` и читается без биометрии. Кроме того, проверяется `canEvaluatePolicy(.deviceOwnerAuthentication)`, а вызывается `evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics)`. | `KeychainService.swift:52`, `BiometricAuthService.swift:25,33`, `LoginViewModel.swift:119` |
| A3 | 🔴 | **Слабый KDF:** PBKDF2-SHA256 с 4096 итерациями (OWASP рекомендует ≥600 000). Особенно опасно для `.o2fa`-файлов и CloudKit: там лежат salt и KVC с известной структурой, что позволяет перебирать пароль офлайн. | `CryptoService.swift:22` |
| A4 | 🔴 | Экспорт выгружает и удалённые (soft-deleted) аккаунты. | `ExportViewModel.swift:31` |
| A5 | 🟠 | На Mac авто-блокировки нет вообще: observers выключены под Catalyst, настройка таймаута скрыта. | `Core2FA_ViewModel.swift:240`, `PreferencesView.swift` |
| A6 | 🟠 | `onReceive` без точки: вызывается `self.onReceive(...)`, и результат становится вторым child у `NavigationView`. Скорее всего подписка не активна, и по таймауту экран не закрывается — остаётся только blur. ⚠️ | `ContentView.swift:48` |
| A7 | 🟠 | Коды и секреты копируются в `UIPasteboard.general` без `localOnly` и `expirationDate`: уходят через Universal Clipboard на другие устройства и лежат в буфере бессрочно. | `CodePreview.swift:70`, `ExportServiceView.swift:37` |
| A8 | 🟠 | Выключение синка на одном устройстве удаляет все данные в iCloud — для всех устройств. | `PreferencesViewModel.swift:60-67` |
| A9 | 🟠 | `PublicEncryptData` создаётся со случайным recordID в default zone. Отсюда дубликаты, а `records.first` возвращает произвольную запись. | `PublicEncryptData.swift:27`, `LoginViewModel.swift:148` |
| A10 | 🟠 | Модель не хранит `algorithm/digits/period`, `otpauth://` разбирается заменой подстрок. Для аккаунтов с SHA256, 8 цифрами или периодом 60 с генерируются неверные коды. HOTP из legacy-импорта показывается как TOTP. | `AccountData.swift`, `AddCodeView.swift:164-223`, `Core2FA_ViewModel.swift:57` |
| A11 | 🟠 | Возможные краши: `item.value!`, `fatalError`, `try!`, `insert` по индексу 3 для коротких кодов, 5× `as! AppDelegate`. | `AddCodeView.swift:207`, `ExportServiceView.swift:77`, `O2FADocument.swift:40`, `CryptoService.swift:19`, `CodePreview.swift:21` |
| A12 | 🟠 | Retain cycles: `Timer(target: self)` и замыкание `realm.observe` удерживают VM, а вместе с ним и ключ в памяти. `LoginViewModel` обнуляет `core` без вызова `free()`. | `Core2FA_ViewModel.swift:162,165`, `LoginViewModel.swift:62,113` |
| A13 | 🟡 | God object `Core2FA_ViewModel` (~400 строк). `isPasswordValid` и `isKeyValid` дублируются, получение salt/IV скопировано 4 раза. «Валидация» имеет побочные эффекты — пишет в Keychain. | `Core2FA_ViewModel.swift` |
| A14 | 🟡 | Глобальное состояние: синглтоны, статические сервисы, `UIApplication.shared.delegate as! AppDelegate` для управления `SyncEngine` из 4 мест. Нет DI, поэтому нет тестов. | ViewModels |
| A15 | 🟡 | Навигация через скрытый `NavigationLink(isActive:)` (deprecated) и вложенные `NavigationView`. | `LoginView.swift:121-132`, все экраны |
| A16 | 🟡 | Таймер: `Timer` с декрементом, период 30 с захардкожен, текущая секунда берётся через `DateFormatter("ss")`. Все записи расшифровываются на main thread при каждом изменении Realm. | `Core2FA_ViewModel.swift:44-52,165,227-237` |
| A17 | 🟡 | Зависимости: Realm (MongoDB прекратила поддержку Atlas Device SDK), IceCream — форк, закреплённый по ревизии, KeychainAccess — по ветке `master`, CryptoSwift при наличии CryptoKit. | `Package.resolved` |
| A18 | 🟡 | Нет тестов, CI — заброшенный Travis (Xcode 12, iOS 14), `xcuserdata` закоммичен, в репозитории тяжёлые gif и psd. | `.travis.yml`, `open2fa.xcodeproj/xcuserdata` |
| A19 | 🟡 | Ошибки передаются как `String?` и `Int` вместо типов. Сообщения в VM не локализованы, есть самописный `String.localize`. | `ExportViewModel.swift:74-80`, `ImportViewModel.swift:105-109` |
| A20 | 🟡 | Info.plist: `UIRequiredDeviceCapabilities = armv7`, неиспользуемый `fetch` в background modes. Тип `.o2fa` не задекларирован (`UTType(filenameExtension:)!`), поэтому файл нельзя открыть из Files или AirDrop. | `Info.plist:65`, `O2FADocument.swift:21` |

---

## 2. Целевая архитектура

### Принципы
- **Слои:** Core (чистый Swift, без UI и IO) → Data (хранилище, Keychain, CloudKit) → App/Features (SwiftUI). Зависимости направлены только вниз.
- **Явный state machine приложения:** `onboarding → locked → unlocked(VaultSession)`. Ключ существует только внутри `VaultSession` и уничтожается при блокировке.
- **Протоколы и DI** для всех сервисов с IO: это даёт тестируемость и previews без Keychain и Realm.
- **Версионированные форматы:** запись, метаданные хранилища, файл экспорта.
- **Swift Concurrency:** UI-модели работают на `@MainActor`, KDF и массовая (де)шифрация — вне main thread.

### Структура
```
open2fa/
├─ App/
│  ├─ Open2FAApp.swift          // @main App + @UIApplicationDelegateAdaptor
│  ├─ AppModel.swift            // state machine: onboarding / locked / unlocked
│  └─ Dependencies.swift        // контейнер зависимостей (live / preview / test)
├─ Features/
│  └─ Onboarding/ Unlock/ Codes/ AccountEditor/ Scanner/ Settings/ Transfer/
├─ Services/
│  ├─ LockController.swift      // scenePhase, таймаут, privacy overlay (iOS + Mac)
│  ├─ BiometricAuthenticator.swift
│  ├─ KeyStore.swift            // Keychain с SecAccessControl
│  └─ ClipboardService.swift
├─ Data/
│  ├─ AccountRepository.swift   // протокол + RealmAccountRepository (позже GRDB/SwiftData)
│  ├─ VaultMetaStore.swift      // salt, параметры KDF, wrapped DEK
│  └─ Sync/CloudSyncService.swift
└─ Resources/                   // Localizable.xcstrings, Assets
Packages/Open2FACore/           // локальный SPM-пакет, `swift test` без симулятора
├─ Sources/
│  ├─ OTP/                      // TOTP/HOTP: SHA1/256/512, 6–8 цифр, period
│  ├─ OTPAuthURI/               // парсер и сериализатор otpauth://, otpauth-migration://
│  ├─ VaultCrypto/              // v1 (совместимость) + v2 (CryptoKit, KEK/DEK)
│  └─ Transfer/                 // .o2fa v1/v2, legacy, импорт сторонних форматов
└─ Tests/
```

### Поток данных
```
SwiftUI View ──► Feature Model (@Observable, @MainActor)
                    │
                    ▼
               VaultSession ──(DEK)──► VaultCrypto (Core)
                    │
                    ▼
            AccountRepository ◄──► CloudSyncService (CloudKit)
                    │
                 Storage (Realm → GRDB/SwiftData)
```

---

## 3. План по фазам

### Фаза 0 — Критичные исправления (без рефакторинга)
Цель — точечно закрыть баги и уязвимости, чтобы выпустить их hotfix-релизом.

#### 0.1 Экспорт без удалённых аккаунтов (A4)
- `ExportViewModel.swift:31`: фильтровать `!$0.isDeleted`, как в `Core2FA_ViewModel.fetchAccounts`. Лучше вынести `fetchActiveAccounts()` в `StorageService` и использовать в обоих местах.
- **DoD:** удалённый аккаунт не попадает в `.o2fa`, повторный импорт его не «воскрешает».

#### 0.2 Защита от потери данных при переносе устройства (A1)
- Хранить несекретные метаданные (`salt`, `kvc`, `iv_kvc`) **рядом с данными**: файл `Application Support/vault-meta.json` попадает в бэкап вместе с Realm. Копию в Keychain оставить для обратной совместимости.
- При старте: если метаданные есть в Keychain, но нет в файле — записать в файл; если наоборот — восстановить Keychain из файла.
- Сделать `isPasswordValid` и `isKeyValid` **чистыми функциями** без записи в Keychain. Salt и KVC создаются только в явном сценарии «создать хранилище» (онбординг).
- Если `AccountObject`-ы есть, а метаданных нет нигде — не создавать новое хранилище, а показать экран восстановления (`PublicEncryptData` из iCloud или импорт файла).
- Считать записи, которые не удалось расшифровать, и показывать предупреждение вместо молчаливого `compactMap`.
- **DoD:** сценарий «удалить элементы Keychain, оставить Realm и UserDefaults» → приложение не принимает произвольный пароль, данные открываются правильным паролем. На это есть unit-тест.

#### 0.3 Авто-лок на Mac и надёжная блокировка (A5, A6, A12)
- `ContentView.swift:48`: `onReceive` → `.onReceive`. ⚠️ Сначала воспроизвести: биометрия выключена, таймаут 15 с, уйти в фон на 20 с, вернуться → ожидается возврат на `LoginView`.
- Заменить `UIApplication.willResignActive/didBecomeActive` на `scenePhase` (или `UIScene.willDeactivateNotification/didActivateNotification`): это работает и на Catalyst. Вернуть настройку таймаута на Mac.
- Privacy overlay при `.inactive/.background` на всех платформах: непрозрачная заглушка вместо `blur(5)`.
- `[weak self]` в `Timer` и `realm.observe`. При любом выходе из сессии вызывать teardown, который обнуляет ключ.
- **DoD:** на Mac и iOS после таймаута требуется повторная аутентификация, в app switcher коды не видны, `deinit` VM вызывается после блокировки (проверить через Memory Graph).

#### 0.4 Буфер обмена (A7)
- Новый `ClipboardService.copy(_:expiresIn:)`: `UIPasteboard.general.setItems([[UTType.plainText.identifier: value]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(60)])`.
- Использовать в `CodePreview.swift:70` и `ExportServiceView.swift:37`; для секрета срок — 30 с.
- **DoD:** код не появляется на Mac через Universal Clipboard и исчезает из буфера по истечении срока.

#### 0.5 Устранить возможные краши (A11)
- `AddCodeView.swift:207` → `item.value ?? ""`.
- `ExportServiceView.swift:77` → показать ошибку вместо `fatalError`.
- `O2FADocument.swift:40` и `CryptoService.swift:19` → `try` с пробросом ошибки.
- `CodePreview.swift:21` → группировать цифры только при `count >= 6` (6 → `3+3`, 8 → `4+4`).
- `as! AppDelegate` временно заменить на `as? AppDelegate`; полностью убрать в 3.4.
- **DoD:** `grep -rnE "try!|fatalError|as! |\.value!" open2fa` ничего не находит (кроме обоснованных мест с комментарием).

#### 0.6 iCloud: не удалять данные всех устройств (A8, A9)
- В настройках два отдельных действия: «Выключить синк на этом устройстве» (только остановить `SyncEngine`) и «Удалить данные из iCloud» (destructive-кнопка с подтверждением).
- `PublicEncryptData` сохранять с фиксированным `CKRecord.ID(recordName: "vault-meta")` через upsert. Читать запись с этим ID, старые дубликаты удалить.
- **DoD:** выключение синка на устройстве A не удаляет данные на устройстве B, в CloudKit Dashboard ровно одна запись `PublicEncryptData`.

#### 0.7 Info.plist и тип файла (A20)
- `armv7` → `arm64`. Убрать `fetch` из `UIBackgroundModes`. Удалить macOS-only ключи `NSDocumentsFolderUsageDescription` и `NSFileProvider*`, если они не нужны.
- Задекларировать `UTExportedTypeDeclarations` (`com.vladvrublevsky.open2fa.vault`, расширение `o2fa`, conforms to `public.data`) и `CFBundleDocumentTypes`. В коде использовать `UTType(exportedAs:)`.
- **DoD:** `.o2fa` из Files или AirDrop открывается в приложении (обработка — задача 6.6).

#### 0.8 HOTP: не показывать неверные коды (A10, временно)
- В `getOTPList` не генерировать TOTP для `.HOTP`, а показывать плашку «HOTP пока не поддерживается». Полная поддержка — в 6.3.

---

### Фаза 1 — Инфраструктура и основа для тестов

#### 1.1 Порядок в репозитории
- `git rm -r --cached open2fa.xcodeproj/xcuserdata` (путь уже есть в `.gitignore`).
- По желанию: перенести `screenshots/*.gif` и `*.psd` (~13 МБ) в Git LFS или GitHub Releases.
- Привести минимальные версии к одной: в проекте `MACOSX_DEPLOYMENT_TARGET = 11.0` и `IPHONEOS_DEPLOYMENT_TARGET[sdk=macosx*] = 16.0`, а в README — macOS 12.

#### 1.2 CI на GitHub Actions
- Удалить `.travis.yml`. Добавить `.github/workflows/ci.yml`: `macos-latest`, актуальный Xcode, кэш SPM, `xcodebuild build test` для iOS Simulator и `swift test` для `Packages/Open2FACore`.
- **DoD:** CI зелёный на PR.

#### 1.3 Тестовый таргет
- Добавить `open2faTests` и включить его в схему (секция `Testables` сейчас пуста).
- Первые тесты: round-trip `CryptoService`, Codable для `AccountData`, расшифровка golden-файлов (см. 2.4).

#### 1.4 Линтинг и язык
- SwiftLint (`force_unwrapping`, `force_try`, `force_cast` как ошибки) и SwiftFormat.
- `SWIFT_VERSION` 5.0 → Swift 6 language mode поэтапно: сначала `SWIFT_STRICT_CONCURRENCY = targeted`, затем `complete`.

#### 1.5 Зависимости
- KeychainAccess закрепить на версии `4.2.2` вместо ветки `master`.
- IceCream и Realm до фазы 5 без необходимости не обновлять.

#### 1.6 Документация по безопасности
- `SECURITY.md`: модель угроз, описание криптографии (KDF, AEAD, где лежат ключи), спецификация `.o2fa` v1 (позже v2), контакт для responsible disclosure. Для open-source 2FA-приложения это основной документ доверия.

---

### Фаза 2 — Пакет `Open2FACore` (чистая логика с тестами)

#### 2.1 Создать локальный SPM-пакет
- `Packages/Open2FACore`, `platforms: [.iOS(.v15), .macCatalyst(.v15)]` (поднять вместе с 3.1). Подключить к app-таргету.

#### 2.2 OTP-движок
- `OTPParameters { algorithm: .sha1/.sha256/.sha512, digits: 6...8, kind: .totp(period) / .hotp(counter) }`.
- Реализация на `CryptoKit.HMAC` (~50 строк) — после неё SwiftOTP можно удалить. API: `code(for secret: Data, params: OTPParameters, at date: Date) -> String`, `remaining(at:) -> TimeInterval`.
- Тесты на векторах RFC 6238 (Appendix B: SHA1/256/512, 8 цифр) и RFC 4226 (Appendix D).

#### 2.3 Парсер и сериализатор `otpauth://`
- `OTPAuthURI.parse(_:) throws -> AccountDraft`:
  - схемы `totp|hotp`;
  - label `Issuer:Account` с percent-decoding;
  - параметры `secret`, `issuer` (приоритетнее префикса в label), `algorithm`, `digits`, `period`, `counter`;
  - нормализация secret: пробелы, нижний регистр, `=`.
- `OTPAuthURI.serialize(_:) -> URL` с корректным percent-encoding. Сейчас issuer не кодируется — `ExportServiceView.swift:87`.
- Обёртка над `GAuthDecrypt` для `otpauth-migration://`, сохраняющая algorithm, digits и HOTP.
- Тесты: пробелы, `%3A`, юникод, отсутствие issuer, конфликт issuer, невалидный base32.

#### 2.4 Форматы и совместимость
- Перенести `AccountsFileStruct`, `CodesFile_legacy` и `CoreOpen2FA_AccountData` (`tmp_core2fa.swift`) в `Transfer/` под понятными именами (`O2FAFileV1`, `LegacyCodesFile`).
- **Golden-файлы:** текущей версией приложения создать `.o2fa` с известным паролем и legacy-файл, положить в `Tests/Fixtures`. Тест: расшифровать → получить ожидаемый список. Это страховка для всех последующих изменений криптографии.

#### 2.5 Расширить модель аккаунта
- Добавить в `AccountData` поля `algorithm`, `digits`, `period` (через `decodeIfPresent` с дефолтами SHA1/6/30, чтобы старые записи читались как раньше), а также `sortOrder`, `isFavorite`, `tags: [String]`, `iconKey: String?`.
- Enum-ы переименовать в Swift-стиле (`OTPType.totp`), но Codable-значения оставить совместимыми (`"TOTP"`).
- **DoD:** старые записи и файлы читаются (golden-тесты зелёные), новые поля проходят round-trip.

---

### Фаза 3 — Архитектура приложения

#### 3.1 Минимальная версия iOS → 17 (решает владелец, см. §5)
- Даёт `@Observable`, `NavigationStack`, `CKSyncEngine`, SwiftData, `ContentUnavailableView`.

#### 3.2 SwiftUI App lifecycle
- `@main struct Open2FAApp: App` + `@UIApplicationDelegateAdaptor(AppDelegate.self)` — только для push от CloudKit, пока используется IceCream. Удалить `SceneDelegate`, настройку titlebar для Catalyst перенести в модификаторы `WindowGroup`.

#### 3.3 `AppModel` — state machine
```swift
@Observable @MainActor
final class AppModel {
    enum State { case onboarding, locked, unlocked(VaultSession) }
    private(set) var state: State

    func createVault(password: String) async throws
    func unlock(password: String) async throws
    func unlockWithBiometrics() async throws
    func lock()   // уничтожает VaultSession вместе с ключом
}
```
- Корневой view делает `switch appModel.state` вместо скрытого `NavigationLink(isActive:)`.
- `LockController` (scenePhase, таймаут, privacy overlay) вызывает `appModel.lock()`.

#### 3.4 Разделить `Core2FA_ViewModel`
| Новый тип | Ответственность |
|---|---|
| `VaultSession` | держит ключ (`SymmetricKey`), CRUD аккаунтов через `AccountRepository`, шифрование и расшифровка |
| `CodesListModel` | список, поиск, сортировка, генерация кодов по тику |
| `AccountEditorModel` | добавление, редактирование, валидация |
| `TransferService` | импорт и экспорт поверх `Open2FACore.Transfer` |
| `CloudSyncService` | всё, что связано с синком; заменяет `UIApplication.shared.delegate as! AppDelegate` |
| `VaultMetaStore` | salt, параметры KDF, KVC или wrapped DEK |

#### 3.5 DI
- `struct Dependencies { accountRepository, metaStore, keyStore, biometrics, sync, clipboard, clock }` в вариантах `.live`, `.preview` и `.test`, передаётся через `@Environment`.
- `.preview` работает in-memory с тестовыми аккаунтами. Он заменяет `Core2FA_ViewModel.TestModel`, который пишет в настоящий Keychain.

#### 3.6 Таймер и генерация кодов
- `TimelineView(.periodic(from: .now, by: 1))` или один `Ticker`. Оставшееся время считать для каждого аккаунта отдельно (у них могут быть разные периоды): `period - now.timeIntervalSince1970.truncatingRemainder(dividingBy: period)`.
- Расшифровка — один раз при unlock или изменении репозитория, вне main thread. Генерация кодов дешёвая и выполняется на каждом тике.

#### 3.7 Навигация и экраны
- `NavigationStack`; Add, Edit и Scanner открываются как sheets; вложенные `NavigationView` удалить.
- Общие компоненты: `CodeRow`, `CountdownRing` (бывший `TimeLeftView`), `SecureEntryView` (пароль и биометрия; сейчас этот UI продублирован в `LoginView` и `AuthView`).
- Иконку биометрии брать из `LAContext.biometryType` (в `AuthView` сейчас захардкожен `faceid`).

#### 3.8 Ошибки и локализация
- Типизированные ошибки (`VaultError`, `TransferError`, `OTPAuthURIError`, все `LocalizedError`) вместо `String?` и `Int`.
- Перейти на String Catalog (`Localizable.xcstrings`), удалить `String.localize`, локализовать сообщения из VM.

**DoD фазы 3:** в UI-слое нет синглтонов и обращений к `UIApplication.shared.delegate`; каждая feature-модель покрыта unit-тестами на `.test`-зависимостях; previews работают без Keychain.

---

### Фаза 4 — Crypto v2 и миграция

#### 4.1 Схема ключей KEK/DEK
- Записи шифруются случайным **DEK** (256 бит). **KEK** = KDF(пароль, salt) только оборачивает DEK: `wrappedDEK = AES-GCM(KEK, DEK)`.
- Что это даёт:
  - смена пароля и усиление KDF сводятся к повторной обёртке одного DEK, без перешифровки всех записей и лавины изменений в CloudKit;
  - биометрия хранит DEK;
  - KVC не нужен: успешное снятие обёртки и есть подтверждение верного пароля.

#### 4.2 KDF
- PBKDF2-HMAC-SHA256 через CommonCrypto (`CCKeyDerivationPBKDF`, нативно и быстро), ≥600 000 итераций. Альтернатива — Argon2id (memory-hard, но требует зависимость, см. §5).
- Параметры хранить в метаданных: `{ "v": 2, "kdf": "pbkdf2-sha256", "iter": 600000, "salt": "<32 байта, base64>" }`. Salt генерировать через `SecRandomCopyBytes`, а не набором символов из алфавита.
- KDF выполнять вне main thread и показывать индикатор.

#### 4.3 AEAD на CryptoKit
- `AES.GCM` с 12-байтным nonce. **AAD = id записи + версия формата** — защита от перестановки записей в CloudKit или файле.
- Формат записи: `version (1 байт) || nonce || ciphertext || tag`. v1 (CryptoSwift, 16-байтный IV) поддерживается только на чтение, пока остаются старые записи. ⚠️ Проверить, принимает ли `AES.GCM.Nonce` 16 байт. Если нет — оставить CryptoSwift только для чтения v1.

#### 4.4 Настоящая биометрия
- Хранить DEK в Keychain с `SecAccessControlCreateWithFlags(..., .biometryCurrentSet, ...)` и `kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly`. Читать с `LAContext` (`kSecUseAuthenticationContext`) — один системный промпт.
- При изменении набора биометрии ключ становится недействительным: вход по паролю и повторное сохранение.
- Убрать `BiometricAuthService` как отдельную UI-проверку.

#### 4.5 Миграция v1 → v2
1. При первом успешном unlock старым ключом: сгенерировать DEK, перешифровать все записи, записать `VaultMeta v2` локально, в CloudKit и в Keychain, удалить старые `key` и `kvc`.
2. Миграция атомарная и идемпотентная: флаг в метаданных, при сбое — повтор при следующем запуске, старые записи удаляются только после успешной записи новых.
3. **Выпуск в два этапа** (инвариант 2): релиз N умеет читать v2, но пишет v1; релиз N+1 запускает миграцию и пишет v2. В метаданных CloudKit хранить `minReaderVersion`; если старое приложение видит несовпадение, оно показывает «обновите приложение» вместо пустого списка.

#### 4.6 Смена мастер-пароля (новая функция)
- Settings → «Сменить пароль»: старый пароль, новый пароль дважды → новая обёртка DEK → обновить метаданные локально и в CloudKit.

#### 4.7 Экспорт v2
- `.o2fa` v2: `{ "format": "o2fa", "version": 2, "kdf": {...}, "nonce": "...", "ciphertext": "..." }`. Пароль экспорта может отличаться от мастер-пароля. Импорт v1 сохраняется.

**DoD фазы 4:** golden-тесты v1 зелёные; есть тесты миграции (хранилище v1 → v2, прерывание посередине → повтор); без верной биометрии DEK не читается (проверка на устройстве).

---

### Фаза 5 — Хранилище и синхронизация

#### 5.1 Синк на `CKSyncEngine` (iOS 17) вместо IceCream
- Сохранить схему CloudKit: зона `AccountObjectsZone`, recordType `AccountObject`, поля `iv`, `account_data`, `isDeleted`. Тогда ничего не придётся перезаливать, а старые версии приложения продолжат видеть данные.
- Метаданные хранилища (`vault-meta`) перенести в ту же зону.
- Конфликты: last-writer-wins по `modified_date` (добавить в record незашифрованное поле `modifiedAt`) плюс tombstones для удалений.
- Показывать состояние синка в Settings: время последней синхронизации, ошибки, `CKAccountStatus`.

#### 5.2 Отказ от Realm
- Варианты (решение — в §5): **GRDB** (SQLite, предсказуемо, легко тестировать) или **SwiftData** (нативно, но меньше контроля). Записей десятки или сотни, Realm для этого избыточен. К тому же он раздувает бинарник и ломается на новых Xcode (см. коммит «Fix for Xcode 16»).
- Реализовать `AccountRepository` на новом движке. Одноразовая миграция Realm → новое хранилище при запуске: со сверкой количества записей и сохранением realm-файла до успешного завершения.
- После миграции удалить RealmSwift и IceCream.

#### 5.3 Защита файлов
- Оценить `FileProtectionType.complete` для базы. Учесть фоновый синк при заблокированном устройстве — возможно, подойдёт `completeUnlessOpen`. По умолчанию не исключать базу из бэкапа.

---

### Фаза 6 — Функционал

Приоритет: **P1** — заметная польза при небольших затратах, **P2** — важно, **P3** — по желанию.

| # | P | Функция | Заметки |
|---|---|---|---|
| 6.1 | P1 | Поиск по issuer и name | `.searchable` в `CodesListModel` |
| 6.2 | P1 | Сортировка, ручной порядок (drag), избранное сверху | поля `sortOrder`, `isFavorite` из 2.5 |
| 6.3 | P1 | Полная поддержка HOTP | кнопка «следующий код», counter сохраняется и синкается |
| 6.4 | P1 | SHA256/SHA512, 8 цифр, период 60 с | на основе 2.2/2.3; поля в ручном вводе в разделе «Дополнительно» |
| 6.5 | P1 | Импорт в существующее хранилище с дедупликацией (secret + issuer + name) и предпросмотром добавляемого | сейчас импорт доступен только на онбординге |
| 6.6 | P1 | Открытие `.o2fa` из Files/AirDrop через `onOpenURL` | после 0.7 |
| 6.7 | P1 | Скан QR из фото или скриншота (`PhotosPicker` + Vision `VNDetectBarcodesRequest`), вставка `otpauth://` из буфера | на Mac нет камеры, так что это основной способ добавления |
| 6.8 | P1 | Показ следующего кода, когда до смены меньше 5 с; копирование по тапу с haptic | |
| 6.9 | P2 | Импорт из Aegis, 2FAS, Raivo, Ente Auth, Bitwarden, andOTP и текстового списка `otpauth://` | парсеры в `Open2FACore/Transfer`, тесты на примерах файлов |
| 6.10 | P2 | Экспорт в открытом виде (список `otpauth://` или JSON, совместимый с Aegis) с явным предупреждением; пакетный QR для Google Authenticator (`otpauth-migration`) | |
| 6.11 | P2 | Иконки сервисов по issuer из офлайн-набора в бандле | без сетевых запросов |
| 6.12 | P2 | Теги и папки | поле `tags` |
| 6.13 | P2 | Accessibility: Dynamic Type, VoiceOver читает код по цифрам, Reduce Motion для кольца, контраст | |
| 6.14 | P2 | Напоминание о бэкапе, если iCloud выключен и экспорта не было N дней | |
| 6.15 | P2 | Скрытие секрета и QR при записи экрана (`sceneCaptureState` / `UIScreen.isCaptured`) | |
| 6.16 | P3 | Steam Guard (5 символов, свой алфавит) | |
| 6.17 | P3 | Опция «скрывать коды до тапа» | |

---

### Фаза 7 — Расширения платформы (после фаз 3–5)

Все пункты требуют **App Group** (общее хранилище) и **общей Keychain access group**. Доступ к DEK — только через биометрию или пароль.

| # | Функция | Заметки |
|---|---|---|
| 7.1 | AutoFill одноразовых кодов (iOS 18+): Credential Provider Extension с `ASOneTimeCodeCredentialIdentity` | самая полезная интеграция для 2FA-приложения: код подставляется прямо в Safari и другие приложения |
| 7.2 | Виджет или Control (WidgetKit) | только по согласию пользователя, `.privacySensitive()`, без кодов на заблокированном экране |
| 7.3 | App Intents: «Скопировать код для X» | только с аутентификацией |
| 7.4 | Apple Watch | ключ хранится на часах отдельно — сначала оценить модель угроз |
| 7.5 | Нативный macOS-таргет с `MenuBarExtra` | альтернатива Catalyst; решать после оценки спроса |

---

## 4. Порядок и зависимости

```
Фаза 0 (hotfix-релиз)
   └─► Фаза 1 (CI, тесты) ─► Фаза 2 (Core + golden-тесты)
                                   └─► Фаза 3 (архитектура, iOS 17)
                                          ├─► Фаза 4 (crypto v2, в два этапа)
                                          └─► Фаза 5 (CKSyncEngine, отказ от Realm)
                                                 └─► Фаза 7 (расширения)
```
Фаза 6: задачи 6.1, 6.2, 6.8 — после 3.4; 6.3 и 6.4 — после 2.2 и 2.3; 6.5–6.7 — после фазы 3; остальное — в любом порядке после фазы 3.

Не совмещать в одном PR изменение формата хранения и UI-рефакторинг.

---

## 5. Открытые решения (за владельцем)

| Вопрос | Варианты | Рекомендация |
|---|---|---|
| Минимальная iOS | 15 (сейчас) / 16 / 17 | **17**: `CKSyncEngine`, `@Observable`, SwiftData; доля устройств ниже iOS 17 в 2026 году невелика |
| KDF | PBKDF2-SHA256 600k (без зависимостей) / Argon2id (нужна libsodium или аналог) | PBKDF2 600k сейчас; формат метаданных позволяет сменить KDF позже |
| Хранилище | оставить Realm / GRDB / SwiftData | **GRDB** — больше контроля при синке через `CKSyncEngine`; SwiftData — если важнее нативность |
| Mac | Catalyst / нативный macOS | оставить Catalyst до фазы 7 |
| Совместимость в iCloud | сколько релизов продолжать писать v1 | минимум один релиз (выпуск в два этапа) |

# Architecture

Open2FA — локальный 2FA vault (iOS 17+ / Mac Catalyst 17+), SwiftUI.

## Поток данных (формат v2, envelope)

- Записи аккаунтов шифруются случайным **DEK** (256 бит): AES-GCM CryptoKit, nonce 12 байт, **AAD = id записи**.
- Пароль → PBKDF2-HMAC-SHA256 (600_000, соль 16 байт) → **KEK**. KEK только оборачивает DEK (`VaultHeader.wrappedDEK`). Тег GCM заменяет KVC.
- Смена пароля = новый KEK и новый `wrappedDEK`; DEK и записи не меняются, в iCloud идёт только заголовок.
- `VaultHeader`: `iterations, salt, wrappedDEK, legacyWrapped?, dekCheck, revision, minReaderVersion`.
  - `legacyWrapped` — ключ v1 под DEK: любое разблокированное устройство читает v1-записи, пришедшие от старых клиентов, и перешифровывает их.
  - `dekCheck` — константа под DEK: проверка DEK, взятого из Keychain.
- Заголовок: локальный объект Realm `VaultHeaderObject` (в той же транзакции, что и записи; IceCream его не синкает) + одна запись CloudKit `VaultHeader` с фиксированным `recordName`.
- Keychain: только DEK под `.biometryCurrentSet` (если включена биометрия) и, до миграции, материал v1 (salt/IV/KVC/params).
- Бэкап `.o2fa` v8: независим от хранилища — своя соль и ключ от пароля, AES-GCM с AAD `open2fa.backup.v8`.

## Слои

- Views → ViewModels (`@MainActor`) → `AccountRepository` / `SyncCoordinator` / Services.
- `VaultService` — жизненный цикл vault: create, unlock, миграция v1→v2, смена пароля, синхронизация заголовка, бэкап. Единственное место с этой логикой.
- `Core2FA_ViewModel` — сессия: DEK в RAM, расшифрованные аккаунты, таймер кодов, lock/wipe. Крипто-оркестрации в нём нет.
- `SessionController` + `RootView` — владеют сессией. Блокировка = сессия отбрасывается и показывается `LoginView` (нет вложенных `NavigationView` и скрытых `NavigationLink`).
- iCloud: тумблер «Sync on this device» только останавливает `SyncEngine` и пишет `cloudSync`. Удаление из iCloud — отдельная кнопка. Объединение только если `header.dekMatches(session.dek)`; иначе только замена. Ошибки удаления показываются, не глотаются.
- HOTP из legacy виден в списке без кода (`currentCode == nil`), копирование выключено, удаление доступно.
- `undecryptableCount` — живой шифротекст, который не открылся. Такие записи не удаляются и не перезаписываются.
- `.o2fa` — UTType `com.vladvrublevsky.open2fa.vault` (`UTType.o2fa`). Чтение файлов — `BackupReader` (v8 / v7 / legacy).
- `LoginViewModel` — первый запуск, пароль, биометрия, cloud restore.
- `StorageService` — единственный Realm (schemaVersion 2). `KeychainService` — секретный материал (в тестах `inMemory`). `CryptoService` — KDF и AES-GCM.

## Миграция v1 → v2

- Требует пароль (биометрия миграцию не делает; на v1-vault биометрия отключена до первого входа паролем).
- Если включён iCloud: **сначала** заголовок занимается в CloudKit (`ifServerRecordUnchanged`). Проиграв гонку, устройство берёт чужой заголовок и его DEK (по тому же паролю). Только потом перешифровка записей. Без сети с включённым iCloud миграция не выполняется (`cloudUnavailable`), чтобы не разветвить vault.
- Записи и заголовок пишутся одной транзакцией Realm. Затем удаляются v1-элементы Keychain.
- Новые клиенты читают v1 из облака; старые клиенты (master) v2-записи не прочитают.

## Время и коды

- Коды считаются от настенных часов: `counter = floor(now / period)`. Таймер (0.25 с) пересобирает коды только при смене шага у аккаунта.
- `AccountData` хранит `digits`, `period`, `algorithm` (старые записи — 6/30/SHA1 по умолчанию).
- Кольцо (`TimeLeftView`) рисуется `TimelineView` от того же времени, а не от состояния ViewModel.

## Lock

- iOS: `willResignActive` — стирание plaintext и непрозрачный shield; после timeout — биометрия или сброс сессии.
- Mac Catalyst: потеря фокуса **не** блокирует и не закрывает окно (пользователь копирует код в другое приложение). Окно скрыто/свёрнуто → shield + стирание plaintext. Приложение не в фокусе дольше timeout (по умолчанию 5 мин) → блокировка. ⌘L — блокировка вручную.
- Запись экрана / mirroring (`UIScreen.isCaptured`) → shield.

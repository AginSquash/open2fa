# Architecture

Open2FA — локальный 2FA vault (iOS 17+ / Mac Catalyst 17+), SwiftUI.

## Поток данных (формат v2, envelope)

- Записи аккаунтов шифруются случайным **DEK** (256 бит): AES-GCM CryptoKit, nonce 12 байт, **AAD = id записи**.
- Пароль → PBKDF2-HMAC-SHA256 (600_000, соль 16 байт) → **KEK**. KEK только оборачивает DEK (`VaultHeader.wrappedDEK`). Тег GCM заменяет KVC.
- Смена пароля = новый KEK и новый `wrappedDEK`; DEK и записи не меняются, в iCloud идёт только заголовок.
- `VaultHeader`: `iterations, salt, wrappedDEK, legacyWrapped?, dekCheck, revision, minReaderVersion`.
  - `legacyWrapped` — ключ v1 под DEK: любое разблокированное устройство читает v1-записи, пришедшие от старых клиентов, и перешифровывает их.
  - `dekCheck` — константа под DEK: проверка DEK, взятого из Keychain.
- Заголовок: локальный объект SwiftData `StoredVaultHeader` (не синкается вместе с аккаунтами) + одна запись CloudKit `VaultHeader` с фиксированным `recordName`.
- Keychain: только DEK под `.biometryCurrentSet` (если включена биометрия) и, до миграции, материал v1 (salt/IV/KVC/params).
- Бэкап `.o2fa` v8: независим от хранилища — своя соль и ключ от пароля, AES-GCM с AAD `open2fa.backup.v8`.

## Слои

- Views → `AppModel` (`@Observable`) → `CodesListModel` / `AccountEditorModel` / `SettingsModel` → `AccountRepository` / `VaultService` / `SyncCoordinator`.
- `Dependencies` (`.live` / `.preview` / `.test`) — единственное место, где собирается граф. Во вью и моделях нет `.shared`.
- `VaultService` — экземпляр: create, unlock, миграция v1→v2, смена пароля, заголовок, бэкап.
- `AppModel` — фазы `onboarding` / `locked` / `unlocked`. `LockController` слушает `scenePhase`: на iPhone стирает plaintext при уходе в inactive, на Mac — только в background и по таймауту без фокуса.
- Хранилище: SwiftData (`VaultStore`), файл не исключён из бэкапа, защита `completeUntilFirstUserAuthentication`. CloudKit у SwiftData выключен.
- Первый запуск после обновления копирует Realm (`default.realm`) в SwiftData и сверяет количество. Файл Realm удаляется только после следующего успешного unlock. Пока копирование не удалось, новый vault не создаётся (`needsRecovery`). Realm остаётся в бинарнике только ради этого чтения.
- iCloud: `CKSyncEngine` в зоне `AccountObjectsZone`, тип `AccountObject`, поля `iv`, `account_data`, `cipherVersion`, `isDeleted` (байты, как у IceCream). Дополнительное поле `modifiedAt` старые клиенты игнорируют; если его нет, берётся дата записи на сервере. Удаление — tombstone, шифротекст затирается.
- Состояние синка (последнее время, ошибка, `CKAccountStatus`) видно в Settings.
- HOTP полностью: счётчик хранится в записи, кнопка «Next code» перешифровывает её. `otpauth://hotp` читается вместе с `counter`.
- Новые поля `AccountData` (`sortOrder`, `isFavorite`, `tags`, `steam`) пишутся с дефолтами и `decodeIfPresent`.
- Импорт Aegis / 2FAS / Raivo / andOTP / Bitwarden / списка `otpauth://` — `ForeignBackup`. Зашифрованные экспорты отклоняются.
- AutoFill (iOS 18) и виджет пишут данные в App Group только после тумблера. В файле виджета нет кодов. AutoFill-файл — шифротекст; код выдаётся только после биометрии (`CopyCodeIntent`).
- OTP, `otpauth` и форматы `.o2fa` живут в локальном пакете `Packages/Open2FACore`. `swift test --package-path Packages/Open2FACore` гоняет RFC-векторы и golden-файлы без симулятора. CryptoSwift в пакете нужен только для чтения v7 и legacy.

## Миграция v1 → v2

- Требует пароль (биометрия миграцию не делает; на v1-vault биометрия отключена до первого входа паролем).
- Если включён iCloud: **сначала** заголовок занимается в CloudKit (`ifServerRecordUnchanged`). Проиграв гонку, устройство берёт чужой заголовок и его DEK (по тому же паролю). Только потом перешифровка записей. Без сети с включённым iCloud миграция не выполняется (`cloudUnavailable`), чтобы не разветвить vault.
- Записи и заголовок пишутся одним `ModelContext.save()`. Затем удаляются v1-элементы Keychain.
- Новые клиенты читают v1 из облака; старые клиенты (master) v2-записи не прочитают.

## Время и коды

- Коды считаются от настенных часов: `counter = floor(now / period)`. Таймер (0.25 с) пересобирает коды только при смене шага у аккаунта.
- `AccountData` хранит `digits`, `period`, `algorithm` (старые записи — 6/30/SHA1 по умолчанию).
- Кольцо (`TimeLeftView`) рисуется `TimelineView` от того же времени, а не от состояния ViewModel.

## Lock

- iOS: `willResignActive` — стирание plaintext и непрозрачный shield; после timeout — биометрия или сброс сессии.
- Mac Catalyst: потеря фокуса **не** блокирует и не закрывает окно (пользователь копирует код в другое приложение). Окно скрыто/свёрнуто → shield + стирание plaintext. Приложение не в фокусе дольше timeout (по умолчанию 5 мин) → блокировка. ⌘L — блокировка вручную.
- Запись экрана / mirroring (`UIScreen.isCaptured`) → shield.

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
- Приложение и UI-тесты компилируют общий `open2fa/DesignSystem/AccessibilityID.swift`. В тестах используется `typealias A11y = AccessibilityID`. Стеклянные поверхности оформлять исключительно через `CalmGlass.swift` (нативный Liquid Glass на iOS 26+, fallback на iOS 17–18, непрозрачная поверхность при `accessibilityReduceTransparency`).
- UI-тесты запускаются через `./scripts/test-ui.py` на отдельных симуляторах iPhone, SE и iPad. В CI выполняется та же команда. Для быстрой проверки десяти сценариев на одном iPhone есть `./scripts/test-ui.py --only smoke`. Порог покрытия проверяется при полном запуске. Для нативного Mac нужен `--include-mac` и свободное активное окно. См. [инструкцию](../../open2faUITests/README.md). Тумблер жать по правой кромке (координата ~0.92). Внешняя ячейка Switch не переключает внутренний. `typeSecure` поднимает поле над клавиатурой и проверяет фокус.
- Компактный экран iPhone Duo можно проверить через `./scripts/test-ui.py --only duo` при наличии отдельного образа симулятора. Для возврата используй `goBack`, для ухода в фон и повторной активации — `leaveAndReturn`. На Duo кнопка возврата может находиться в боковой полосе системы, а Home в XCTest может оставить приложение активным.
- Для проверок перезапуска в `PersistenceUITests` передавай один UUID через `diskVault` только внутри одного теста. SwiftData и настройки переживут завершение приложения в отдельном временном каталоге и наборе настроек. Keychain и облако остаются в памяти. Флаг `-uiFailFirstWrite` останавливает первую транзакцию изменения аккаунтов до записи на диск.
- Скрипт проверяет тайм-ауты анимаций XCTest и отказы UIKit при показе экранов в журнале приложения на тестовых симуляторах. При повороте формы проверяй положение активного поля через `checkFieldAfterRotation`.
- При `-uiTesting` метод `UITestLaunch.testDefaults()` создаёт изолированный набор настроек и применяет `-uiDefaults`. Хранилище, биометрия и облако используют тестовые зависимости. Импорт из буфера читает отдельный `UIPasteboard`. Для долгого нажатия с системным контекстным меню применяется `-uiStaticMenus`. Остальные сценарии сохраняют анимации.
- Для пакета запускайте `swift test --package-path Packages/Open2FACore`. Для тестов приложения подойдёт `xcodebuild -project open2fa.xcodeproj -scheme open2fa -destination 'platform=iOS Simulator,name=iPhone 17' -collect-test-diagnostics never test`. В CI используется первый доступный симулятор iPhone.
- Полный прогон UI проверяет список тестов из Xcode и данные `xccov`. Должны выполниться все SwiftUI `var body: some View`, методы модификаторов, стилей кнопок и фигур, а также каждый файл в `open2fa/Views`. Для каждого общего идентификатора нужны ссылка в тестах и обращение из успешного сценария в журнале XCTest. Процент покрытия строк выводится отдельно.
- Локальный `report.html` показывает результат по устройствам, список тестов и снимки симуляторов из `capture()`. В галерею попадают только именованные снимки успешных сценариев на синтетических данных. Диагностика Mac остаётся в `.xcresult`.
- Профиль `--only motion` входит в полный прогон и записывает только отдельный симулятор iPhone. В `scanner.mp4` проверяется переход от видоискателя к подтверждению. Если нижняя часть формы остаётся белой 80 мс, проверка завершается ошибкой. При изменении палитры или расположения кнопки сверьте видео с условиями в `scripts/transition-frames.swift` и `scanner_transition`.
- Сборка: RealmSwift 20.0.4+ (сейчас 20.0.6) ещё линкуется для одноразового чтения `default.realm`. Версии 10.x не собираются на Xcode 26.4+: s2 специализирует `std::is_pod`. После того как пользователи обновятся, пакет можно убрать. IceCream удалён. Минимальная iOS — 17.0. Тестовый таргет линкует RealmSwift сам: в 20.x библиотека статическая.
- KeychainAccess 4.2.2 лежит локально в `Packages/KeychainAccess` (без unsafe linker flag: Xcode 26 не принимает его у remote-пакета). Тестовый таргет — Swift 6. OTP на CryptoKit, SwiftOTP удалён.
- `screenshots/` (~15 МБ) остаются в git: перевод в LFS переписывает историю.

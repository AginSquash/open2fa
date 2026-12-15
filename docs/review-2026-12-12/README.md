# Open2FA · ревью проекта 12 декабря 2026 года

> **Архив ревью.** Замечания, снимки экрана и диагностические тесты относятся к версии `a3cdda9` до исправлений. В [плане](PLAN.md) замечания разбиты по этапам. В [протоколе от 13 декабря](TEST_RUNS.md) собраны результаты этапов 0–9 и перечислены оставшиеся проверки перед выпуском.

Ветка `feat/calm-vault-ui`, коммит `a3cdda9` и локальная версия схемы UI-тестов. **Рекомендация — отложить выпуск до исправления P1.** В первую очередь стоит закрыть потерю свежих правок, неправильный выбор пароля при восстановлении и открытие сессии из фона.

**29 замечаний** — 5 P1, 18 P2 и 6 P3. Все пять P1 воспроизводятся на локальных данных либо на модели с тестовым облаком. Результат отправки в настоящий CloudKit остаётся непроверенным.

| Где начать | Что проверять |
|---|---|
| 1–5. Риски для данных и доступа | Свежие правки поверх старого списка, конфликт в iCloud, восстановление из фона, пароль резервной копии и объединение аккаунтов |
| 6–11. Состояние хранилища | Смена пароля, повторное подключение и поведение после ошибок Keychain |
| 12–16. Перенос | Счётчик HOTP, пропуски 2FAS, размер экспорта, Unicode и отсутствие сети |
| 17–23. Интерфейс | Нечитаемые записи, фильтры, таймеры, инспектор, крупный шрифт и копирование секрета |
| 24–29. Остальные замечания | Названия в QR, уведомление о копировании, камера, VoiceOver, контраст и локализация |

В конце приведены порядок исправлений, [диагностические тесты приложения](ReviewTests.swift), [примеры для ядра](ReviewCore.swift) и результаты штатных прогонов.

Проверены 95 Swift-файлов приложения и 10 файлов исходников Open2FACore, сценарии тестов, локализация, ресурсы, конфигурация проекта и CI. Для зависимостей проверены места интеграции, включая поведение локальной KeychainAccess. Отдельный игнорируемый репозиторий `core-open2fa/` не подключён к этой сборке. Полный аудит исходников сторонних библиотек не проводился.

**Как читать отчёт.** P1 означает риск для доступа к хранилищу или целостности аккаунтов. P2 означает воспроизводимую ошибку сценария либо существенный риск при особых условиях. P3 относится к удобству работы. Метка «тест» означает проверку на тестовых данных. Метка «код» означает вывод по конкретной последовательности вызовов. Ссылки на код ведут к первой строке указанного диапазона.

## P1 · исправить до выпуска

### 1. Закрепление аккаунта откатывает HOTP и может вернуть удалённую запись

**Тест** [`testNewerHOTPInStoreMustNotRewindOnPin`](ReviewTests.swift#L56). В списке счётчик равен 1. Другой экземпляр репозитория сохраняет 25. Пока асинхронная расшифровка ещё не обновила список, закрепляем аккаунт. Повторное чтение из базы возвращает **1**. Пользователь снова получает старый код. При том же порядке операций с удалением запись может вновь появиться в списке.

[`AccountEditorModel.swift:62–88`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/ViewModels/AccountEditorModel.swift#L62) собирает новую запись из снимка `codes`. В [`AccountRepository.swift:206–208,247–253`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Data/AccountRepository.swift#L206) обновление реализовано через общий импорт. В [`VaultStore.swift:294–328`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Services/VaultStore.swift#L294) проверка исходного состояния выполняется только при наличии `expectedImportRows`. Поэтому запись целиком заменяется, даже когда пользователь менял только звезду. Окно для гонки открывает [`AccountRepository.swift:99–110`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Data/AccountRepository.swift#L99). Проверка поколения защищает публикацию результатов расшифровки, но поздняя запись в БД к этому моменту уже произошла.

**Исправление.** Проводить операции по ID над актуальной записью в одной транзакции. Для формы редактирования проверять исходную версию шифротекста, для флага, порядка и счётчика менять только затронутые поля. Запрещать неявное восстановление удалённых записей. Проверить гонки с заменой секрета и удалением, в том числе при перетаскивании списка.

### 2. При слиянии с iCloud конфликтная локальная запись остаётся в очереди отправки

**Тест** [`testDisputedEditMustNotBeOfferedForUpload`](ReviewTests.swift#L32). Локальная запись ожидает отправки. Приходит более новая версия того же ID с другим секретом. В хранилище появляется конфликт `pendingEdit`, одновременно исходящая очередь отдаёт локальную версию. Проверено до формирования исходящей записи. Приём сервером в реальном CloudKit не проверялся.

При первом подключении либо после отключения и повторного подключения [`VaultStore.swift:426–452`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Services/VaultStore.swift#L426) помечает **все** строки на отправку. В [`CloudAccountMerge.swift:13–22`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/Packages/Open2FACore/Sources/Open2FACore/OTP/CloudAccountMerge.swift#L13) флаг `pending` даёт приоритет локальной версии. Затем [`CloudInbox.swift:148–159,185–191,206–228`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Data/CloudInbox.swift#L148) присваивает ей серверные поля для следующей записи и сохраняет конфликт. Фильтр [`CloudInbox.swift:86–90`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Data/CloudInbox.swift#L86) исключает из отправки лишь пакеты без причины конфликта. Его использует [`SyncCoordinator.swift:325–335,346–356`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Data/SyncCoordinator.swift#L325). В результате старый секрет может заместить новый в облаке, а спорное удаление — отмениться. Методы `heldPackets` и `retry` из приложения не вызываются. Пользователь не видит отложенную версию.

**Исправление.** Разделить повторную загрузку и локальное редактирование. Блокировать отправку спорного ID до выбора версии, сохранять обе копии и показывать конфликт. При повторном подключении сначала сопоставить записи. Проверить на двух независимых хранилищах потерю сети, смену секрета и удаление. Чистые записи должны продолжать синхронизацию.

### 3. Восстановление из iCloud может открыть сессию уже после ухода в фон

**Тест** [`testLateRestoreMustRespectBackgroundTimeout`](ReviewTests.swift#L86). Запустить восстановление, отправить события `inactive → background`, дождаться результата, передвинуть тестовые часы на 600 секунд и вернуть приложение в `active`. При отключённой биометрии модель осталась в `unlocked`, коды активны. Проверена модель с тестовым облаком. На физическом устройстве результат зависит от момента завершения операции и приостановки процесса.

Обычный вход в [`AppModel.swift:67–80`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/App/AppModel.swift#L67) сверяет `presentationGeneration`. Восстановление обеих версий в [`LoginViewModel.swift:165–173,201–205`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/ViewModels/LoginViewModel.swift#L165) вызывает `finishUnlock` напрямую. В фоне поколение уже сменилось ([`AppModel.swift:176–188`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/App/AppModel.swift#L176)), а созданный позже `LockController` начинает с `active` и не знает времени ухода в фон ([`LockController.swift:62–63,82–90`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/App/LockController.swift#L62)).

**Исправление.** Выдавать единую метку попытки при старте любого входа. До открытия сессии проверять метку и состояние сцены. Если облачный заголовок уже сохранён, оставить хранилище закрытым и показать штатный вход. Прогнать для v1, v2 и явной блокировки во время восстановления.

### 4. Пароль нового хранилища можно случайно изменить после чтения резервной копии

**Тест** [`testBackupPasswordEditMustInvalidatePreview`](ReviewTests.swift#L70). На первом запуске открыть файл с паролем A, дождаться предпросмотра, отредактировать поле «Пароль резервной копии» на другой допустимый B. Поля нового пароля оставить пустыми. Подтверждение проходит. После блокировки A уже не открывает восстановленные данные. Сам файл сохраняет пароль A.

[`ImportView.swift:92–116,176–198`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/ImportView.swift#L92) оставляет поле редактируемым. [`ImportViewModel.swift:34–43,63–83,87–96`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/ViewModels/ImportViewModel.swift#L34) сохраняет результат расшифровки и при подтверждении снова читает изменяемое поле. Аналогичная проблема возникает при изменении текста во время чтения файла.

**Исправление.** Сделать предпросмотр недействительным при любом изменении источника или пароля. Игнорировать запоздалый результат чтения. Разрешить смену пароля нового хранилища только через отдельную подтверждённую пару полей.

### 5. План импорта пропускает отдельный аккаунт при одновременной замене секрета

**Тест** [`testReplacingSecretMustNotDiscardUniqueIncomingRow`](ReviewTests.swift#L8). В хранилище есть A с секретом X. В файле находятся обновление A с секретом Y и отдельная запись B с секретом X с прежними именем, сервисом и параметрами. После подтверждения обновления остаётся только A/Y. B/X учтён как дубликат, хотя X больше нет в хранилище.

[`ImportPlan.swift:15–35`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/Packages/Open2FACore/Sources/Open2FACore/Transfer/ImportPlan.swift#L15) добавляет новую идентичность в словарь и сохраняет старую. Решение о дубликатах принимается до выбора обновлений. [`AccountRepository.swift:241–245`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Data/AccountRepository.swift#L241) применяет готовый список добавлений независимо от выбора. В обратном варианте можно потерять Y, если запись B содержит Y, а обновление A пользователь отклонил.

**Дополнительно воспроизведено в ядре.** Для HOTP с A/X = 1, обновлением A/Y = 1 и входящим B/X = 25 получено ноль добавлений, одно обновление и один пропуск. Новому секрету Y присвоен счётчик **25** от X. Ветка [`ImportPlan.swift:35–47`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/Packages/Open2FACore/Sources/Open2FACore/Transfer/ImportPlan.swift#L35) ищет ранее добавленное обновление по ID и не сверяет его текущий секрет.

**Исправление.** Строить окончательный набор из текущих записей и выбранных обновлений, затем проверять новые ID на дубликаты. Обновлять предпросмотр при переключении и повторять расчёт в транзакции. Протестировать оба положения переключателя, а также вариант HOTP, где перенос счётчика допустим только между совпадающими секретами.

## P2 · синхронизация и состояние хранилища

### 6. После смены пароля синхронизация может незаметно остановиться

**Код.** При активной синхронизации сменить пароль и затем изменить аккаунт. В [`VaultStore.swift:480–485`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Services/VaultStore.swift#L480) меняется сохранённый `CloudBinding`, включая аутентификатор и дайджест заголовка ([`CloudConnection.swift:6–22`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Services/CloudConnection.swift#L6)). В [`SettingsModel.swift:232–240`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/ViewModels/SettingsModel.swift#L232) обновляется только сессия репозитория. Действующий движок хранит прежний binding. На следующем обмене проверка равенства в [`SyncCoordinator.swift:102–115`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Data/SyncCoordinator.swift#L102) вызывает `stop()`. Новые изменения остаются в БД, до следующего запуска синхронизации. Переключатель по-прежнему включён.

После успешной смены пароля при включённом iCloud вызывать `startVerified(pull: true)` со сверкой поколения. Там уже есть пересоздание движка и повторная постановка в очередь (строки 52–67). Проверить отправку следующей правки без перезапуска и повторного входа.

### 7. Конфликт до резервирования облака блокирует дальнейшие операции

**Тест** [`testChangedHeaderBeforeReservationAllowsLocalRecovery`](ReviewTests.swift#L181). В тестовом облаке заголовок появился после записи локального журнала. После двух попыток продолжения резервирование не произошло и серверные строки не удалялись, но смена пароля вернула `headerConflict`.

В [`CloudReplacement.swift:137–156,172–182,253–271`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Services/CloudReplacement.swift#L137) между проверкой версии и резервированием другой клиент может сменить заголовок. Локальный журнал уже записан. `reserve` отвергает устаревший заголовок, а повтор каждый раз использует тот же снимок. В [`SettingsModel.swift:81–86,193–205`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/ViewModels/SettingsModel.swift#L81) новые действия продолжают старую операцию. Наличие журнала запрещает даже обычную смену пароля ([`VaultService.swift:324`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Services/VaultService.swift#L324)).

Нужна ветка разрешения конфликта до начала изменений на сервере. Сначала сверить владельца операции и маркеры. Только если подтверждено, что операция не захватила облако, предложить сброс предварительного шага и заново показать актуальные данные. При неизвестном результате записи сохранять журнал для безопасного продолжения.

### 8. Полученные в фоне записи могут остаться в ожидании расшифровки

**Код.** Пока сессия приостановлена, [`CloudInbox.swift:77–89`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Data/CloudInbox.swift#L77) сохраняет пакеты. При возврате до автоблокировки [`AppModel.swift:251–266`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/App/AppModel.swift#L251) перечитывает локальный список и вызывает `pull()`. Если движок уже есть, это только запрос к серверу. Если новых пакетов нет, обработка очереди может не запуститься до следующего пакета или полного входа ([`SyncCoordinator.swift:52–58,118–120,271–278`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Data/SyncCoordinator.swift#L52)). Полный вход явно вызывает `drain` в [`AppModel.swift:109–116`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/App/AppModel.swift#L109).

Выполнять обработку очереди при каждом возобновлении сессии после проверки привязки. Проверить возврат в пределах тайм-аута с непустой очередью и пустым ответом сервера.

### 9. После обновления с v1 синхронизация отключается без объяснения

**Тест** [`testV1UpgradeKeepsSyncOrExplainsReconnection`](ReviewTests.swift#L142). Установка v1 с включённым iCloud мигрирует локальные данные и записывает заголовок в тестовое облако. Привязка не создаётся. [`AppModel.swift:83–92`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/App/AppModel.swift#L83) сбрасывает флаг и завершает операцию без сообщения. Это предусмотренное требование повторно подключиться, но пользователь не узнаёт, что дальнейшие изменения остаются только на устройстве. См. также [`VaultService.swift:249–307`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Services/VaultService.swift#L249).

Сохранить требование явного подключения. Показывать отдельный статус «Подключите iCloud заново» с переходом в настройки, пока пользователь не примет решение.

### 10. Устаревший флаг Keychain мешает восстановить биометрию

**Тест** [`testObsoleteBiometricFlagMustBeRepaired`](ReviewTests.swift#L107). В настройках ключ помечен как сохранённый, а Keychain возвращает пустой результат. Биометрический вход сообщает об отсутствии ключа. После правильного входа по паролю с разрешённым сохранением ключа снова нет. [`VaultService.swift:136–140,217–219`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Services/VaultService.swift#L136) полагается на прежний флаг даже после подтверждённого отсутствия ключа. Подсказка на экране входа обещает восстановление ([`LoginView.swift:122–126`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/LoginView.swift#L122)).

Отмечать необходимость повторного сохранения после подтверждённого отсутствия ключа. Выполнять его после успешного ввода пароля и при наличии согласия. Отмену биометрии и временную недоступность Keychain обрабатывать отдельно.

### 11. Ошибка сохранения ключа происходит после записи хранилища

**Тест** [`testImportReportsCommittedRowsIfKeychainFails`](ReviewTests.swift#L165). При отказе записи в тестовый Keychain проверено, что заголовок и один аккаунт уже в базе, а UI-модель вернула ошибку. Для облачной ветки вывод сделан по коду.

В [`VaultService.swift:163–177`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Services/VaultService.swift#L163) создаются заголовок, импортированные записи и флаг инициализации, затем вызов `setKey` может вернуть ошибку. В [`VaultTransfer.swift:142–146`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Services/VaultTransfer.swift#L142) и [`ImportViewModel.swift:97–111`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/ViewModels/ImportViewModel.swift#L97) это выглядит как неудача импорта. Повторный запуск уже встречает созданное хранилище. Восстановление v2 из облака в [`LoginViewModel.swift:165–173`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/ViewModels/LoginViewModel.swift#L165) тоже сохраняет заголовок до вызова Keychain, а флаг синхронизации и запрос записей следуют за ним.

Отделить результат создания от результата настройки биометрии. После подтверждённой записи продолжить вход по паролю и загрузку аккаунтов, сообщить о необходимости заново включить биометрию. Проверить искусственной ошибкой записи в Keychain для каждого способа создания.

## P2 · перенос и восстановление

### 12. При переносе из Google Authenticator теряется более свежий счётчик HOTP

**Тест** [`testHigherCounterFromGoogleMustNotBeSilentlySkipped`](ReviewTests.swift#L21). При одном секрете и счётчике 1 в приложении отсканировать миграционный QR со счётчиком 25. Импорт не сообщает об ошибке, значение остаётся 1. В [`ImportPlan.swift:35–47`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/Packages/Open2FACore/Sources/Open2FACore/Transfer/ImportPlan.swift#L35) это обновление. В [`AccountEditorModel.swift:91–99,144–145`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/ViewModels/AccountEditorModel.swift#L91) подтверждённых обновлений всегда ноль. В [`AddMethodSheet.swift:299–305`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Add/AddMethodSheet.swift#L299) пользователю не предлагают выбор.

Использовать обычный предпросмотр импорта для Google QR. Отдельно показывать переход счётчика с 1 на 25. Не понижать счётчик для того же секрета.

### 13. Импорт 2FAS скрывает часть пропусков

**Тест** [`testDamagedForeignRowsAreReported`](ReviewTests.swift#L155). Две строки, у второй нет блока `otp`. Первая добавляется, вторая исчезает даже из числа пропущенных. В [`ForeignBackup.swift:64–76,120–126`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Services/ForeignBackup.swift#L64) часть записей отбрасывается через `compactMap` до подсчёта ошибок в [`VaultTransfer.swift:108–111`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Services/VaultTransfer.swift#L108).

Возвращать из декодера результат по каждой исходной строке. Перед подтверждением проверять, что количество добавленных, обновлённых, пропущенных и отклонённых в сумме совпадает с исходным количеством. При нуле пригодных строк явно предупреждать до создания хранилища.

### 14. Собственный экспорт может превысить лимит импорта

**Тест ядра.** На 20 000 синтетических записях с длинным полем сервиса `BackupWriter.seal` и кодирование завершились успешно. В двух запусках получилось 36 786 430 и 36 785 599 байт при лимите чтения 33 554 432 байта. Чтение тех же данных сразу вернуло `tooLarge`. Это стрессовый случай. Распространённость таких размеров у пользователей неизвестна.

В [`BackupIO.swift:18–25,98`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/Packages/Open2FACore/Sources/Open2FACore/Transfer/BackupIO.swift#L18) лимит действует только при чтении. В [`O2FADocument.swift:38–40`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Models/O2FADocument.swift#L38) и [`ExportViewModel.swift:65–69`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/ViewModels/ExportViewModel.swift#L65) размер готового файла не проверяется. Проверять итоговый размер до сообщения об успехе. Для больших хранилищ обеспечить читаемый вариант переноса. Тестировать оба края лимита с учётом Base64 и JSON.

### 15. Подтверждение пароля принимает строки, из которых получаются разные ключи

**Тест ядра.** Варианты `Caf\u{e9}-bridge-2026` и `Cafe\u{301}-bridge-2026` выглядят одинаково. Сравнение Swift возвращает равенство. При одинаковой соли и числе итераций ключи разные. Введённый при подтверждении вариант может не открыть хранилище.

В [`OnboardingPasswordView.swift:23–25`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Onboarding/OnboardingPasswordView.swift#L23), [`ChangePasswordView.swift:22–24`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Settings/ChangePasswordView.swift#L22) и [`ImportViewModel.swift:41`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/ViewModels/ImportViewModel.swift#L41) сравнение идёт через `String`. В [`FileCrypto.swift:55–59`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/Packages/Open2FACore/Sources/Open2FACore/Transfer/FileCrypto.swift#L55) используются байты UTF-8. Минимальное совместимое исправление — сравнивать именно байты на всех экранах подтверждения. Изменение нормализации существующих паролей требует версии формата и сохранения возможности входа со старыми ключами.

### 16. Недоступное облако выглядит как пустое

**Тест** [`testOfflineIsNotEmptyCloud`](ReviewTests.swift#L134) и проверка текста в UI. При `URLError.notConnectedToInternet` ручная проверка возвращает `false` без отдельной ошибки. В [`LoginViewModel.swift:259–290`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/ViewModels/LoginViewModel.swift#L259) несколько исходов сводятся к одному значению. В [`OnboardingFlowView.swift:59–64`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Onboarding/OnboardingFlowView.swift#L59) появляется сообщение, что хранилище не найдено. Пользователь может начать создавать другое хранилище, хотя старое доступно после восстановления сети.

Вернуть разные состояния для пустого облака, выхода из iCloud, отсутствия сети, повреждённых данных и найденного хранилища. Предлагать повторную проверку и возврат к выбору способа восстановления. В ветке `isLoadedFromCloud` также нужен явный выход до завершения восстановления ([`LoginView.swift:52–75`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/LoginView.swift#L52), [`PasswordUnlockView.swift:71–118`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Unlock/PasswordUnlockView.swift#L71)).

## P2 · интерфейс и адаптивная вёрстка

### 17. На iPad повреждённое хранилище выглядит пустым

**Симулятор iPad Pro 11″ (M4)**, русский язык, две повреждённые записи, доступных записей нет. Экран показывает «Пока нет аккаунтов» и предлагает добавить аккаунт. [Скриншот iPad](ipad-unreadable.png). Для воспроизведения в Debug используются аргументы `-uiTesting -uiSeedPassword "correct horse battery" -uiBiometrics success -uiBroken 2 -AppleLanguages '(ru)' -AppleLocale ru_RU`. Генерация тестовых строк находится в [`Dependencies.swift:226–232`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/App/Dependencies.swift#L226).

В [`SplitWorkspaceView.swift:141–145,262–272,343–371`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Adaptive/SplitWorkspaceView.swift#L141) предупреждение находится внутри сетки. При нуле читаемых аккаунтов целиком выбирается другая ветка. На Mac Catalyst используется этот же компонент. На [iPhone SE с теми же данными](iphone-unreadable.png) видно сообщение о двух нечитаемых записях. Ниже всё равно стоит противоречивое «Пока нет аккаунтов» ([`CodesListView.swift:268–279`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Codes/CodesListView.swift#L268)).

Вынести предупреждение над обеими ветками. Когда есть нечитаемые записи, сделать первый заголовок явным, например «Не удалось прочитать 2 аккаунта». Показывать «Пока нет аккаунтов» только при отсутствии записей. Проверить состояния «все читаются», «часть читается», «ничего не читается» и «пусто» на обеих раскладках.

### 18. После удаления последнего тега оставшиеся аккаунты исчезают с экрана

**Тест** [`testLastTagRemovalMustNotHideEverything`](ReviewTests.swift#L116). Есть один аккаунт с тегом Work и ещё один без тега. Выбрать Work и удалить помеченный аккаунт. В данных осталась одна запись. Видимых записей ноль. Панель с кнопкой сброса пропала.

В [`CodesListModel.swift:57–64,103–120,127–141`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/ViewModels/CodesListModel.swift#L57) после обновления сохраняется несуществующий `selectedTag`. В [`CodesListView.swift:122–125,142–144`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Codes/CodesListView.swift#L122) фильтры показываются только при наличии тегов. Подсчёт тегов учитывает регистр, а фильтрация игнорирует его. Поэтому Work и work могут показывать одинаковые результаты при разных счётчиках.

При обновлении списка сверять активный тег с новым набором. Привести сопоставление тегов к единому правилу и дать кнопку «Сбросить фильтры» в пустой выдаче. Это также поможет при изменении ширины окна, когда фильтр «Закреплённые» остаётся активным, а боковая панель исчезает ([`ContentView.swift:31–36,49–72`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/ContentView.swift#L31), [`SplitWorkspaceView.swift:74–84`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Adaptive/SplitWorkspaceView.swift#L74)).

### 19. Общий таймер расходится со сроком действия кода

**Код.** Добавить единственный TOTP с периодом 60 секунд. Через 29 секунд после начала периода индикатор в шапке показывает одну оставшуюся секунду, а код действителен ещё 31. Расчёт самого OTP использует период аккаунта. В [`SplitWorkspaceView.swift:51–53,180–181`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Adaptive/SplitWorkspaceView.swift#L51) и [`CodesListView.swift:26–27,102–103`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Codes/CodesListView.swift#L26) в шапку передаётся 30. На iPhone для нестандартного периода есть отдельный бейдж ([`AccountRowView.swift:146–148`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Codes/AccountRowView.swift#L146)). В [`IPadCodeCardView.swift:73–108`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Adaptive/IPadCodeCardView.swift#L73) и [`MacCodeCardView.swift:62–96`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Adaptive/MacCodeCardView.swift#L62) такого отсчёта нет. Проверка также использует все записи, включая скрытые фильтром.

Если у всех видимых временных кодов один период, брать его. При разных периодах показывать отдельные отсчёты и явно обозначить, к чему относится общий таймер. Скрывать его для выдачи из одних HOTP.

### 20. После включения iCloud остаётся предупреждение, что синхронизация отключена

**Тест** [`testBackupReminderTracksEnablingSync`](ReviewTests.swift#L126). После создания хранилища и успешного подключения тестового облака флаг `cloudSync` уже включён, а `backupReminder` всё ещё равен true. Обратная проблема возможна и после отключения.

В [`SettingsModel.swift:44,119–125,154–162,205–207,246–271`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/ViewModels/SettingsModel.swift#L44) напоминание рассчитывается при создании модели и сбрасывается при экспорте или откладывании. Пересчёта при смене подключения нет. Текст в [`VaultBannersView.swift:33`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Codes/VaultBannersView.swift#L33) сообщает пользователю неверное состояние. Пересчитывать напоминание после каждой смены статуса с учётом даты экспорта и срока скрытия.

### 21. Раскрытие кода в инспекторе может перейти на следующий аккаунт

**Риск по коду.** Включить скрытие кодов, открыть инспектор A, раскрыть код и переключиться на B, не закрывая инспектор. [`SplitWorkspaceView.swift:375–379,411–414`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Adaptive/SplitWorkspaceView.swift#L375) изменяет параметр той же структуры представления. В [`AccountDetailView.swift:19,34–36,75–76,175–177`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Detail/AccountDetailView.swift#L19) флаг `revealed` хранится в локальном состоянии и сбрасывается при исчезновении экрана или смене настройки. При сохранении идентичности SwiftUI это состояние может остаться для B. Штатный тест инспектора проверяет только открытие.

Привязать идентичность экрана к ID или хранить ID раскрытого аккаунта. При смене записи сбрасывать раскрытие, временные уведомления и незавершённое подтверждение действий. Проверить сценарий A → B на широком окне с открытым инспектором.

### 22. При крупном тексте сложно отличить аккаунты на iPad

**Симулятор iPad Pro 11″ (M4)**, русский язык, портрет, Dynamic Type `accessibility-extra-extra-large`. [Скриншот с крупным шрифтом](ipad-large-type.png). Даже GitHub превращается в «GitH…», имя пользователя сокращается до «alexan…», фильтры — до «Все а…» и «Закр…». Подсказки сочетаний клавиш внизу теряют почти весь текст. Панель предупреждения на этом же снимке видна, поскольку среди тестовых записей есть две читаемые.

В [`SplitWorkspaceView.swift:17–22,154,172,280`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Adaptive/SplitWorkspaceView.swift#L17) минимальная ширина карточки iPad остаётся 250 pt. В [`IPadCodeCardView.swift:39–56`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Adaptive/IPadCodeCardView.swift#L39) строки однострочные. В [`WorkspaceSidebarView.swift:154–168`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Adaptive/WorkspaceSidebarView.swift#L154) фиксированная высота строки 38 pt. В категориях доступности переносить имя и сервис, перейти на одну колонку, разрешить строкам боковой панели расти. Сочетания клавиш можно убрать в раскрываемое меню. Отдельно проверить две учётные записи одного сервиса с длинным общим префиксом.

### 23. Два пути копирования секретного ключа дают разные гарантии

**Код.** В [`TransferQRSheet.swift:242–252`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Detail/TransferQRSheet.swift#L242) кнопка копирует секрет на 60 секунд через [`SensitivePasteboard.swift:25–37`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Services/SensitivePasteboard.swift#L25) с параметром `localOnly`. Одновременно на тексте с группировкой включено системное выделение. При системном копировании приложение не задаёт эти параметры, а в строке могут остаться разделители. Реальная передача через буфер между устройствами не проверялась.

Оставить один способ копирования с заданным сроком и доступным действием VoiceOver. Проверить состав строки, истечение срока и закрытие экрана.

## P3 · остальные замечания

| № | Наблюдение и источник | Предлагаемое изменение |
|---|---|---|
| 24 | **Тест ядра.** При преобразовании аккаунта в URI и обратно имя `team:alice` без издателя превращается в издателя `team` и имя `alice`. Для издателя `prod:GitHub` и имени `alice` после разбора имя становится `GitHub:alice`. [`OTPAuthURL.swift:67–74,96,122–124`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/Packages/Open2FACore/Sources/Open2FACore/OTPAuthURI/OTPAuthURL.swift#L67). | При формировании QR предупреждать о неоднозначных метках. В парсере учитывать полный префикс явно указанного издателя. Добавить проверку преобразования туда и обратно. |
| 25 | **Код.** Если сразу после копирования перейти в настройки, [`CodesListView.swift:86–89,335–357`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Codes/CodesListView.swift#L86) отменяет задачи очистки, сохраняя `copiedID` и `toastExpiry`. При сохранении состояния в стеке навигации по возвращении может остаться «Скопировано», скрывающее код и кнопку HOTP ([`AccountRowView.swift:81–92`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Codes/AccountRowView.swift#L81)). | Сбрасывать значения при отмене или проверять сроки при возвращении. |
| 26 | **Код.** Статус камеры считывается один раз. Ошибка сканера попадает только в отладочный вывод. При первом отказе в доступе открытый сканер может остаться без объяснения ([`QRScannerView.swift:21,29–33,55–65`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Add/QRScannerView.swift#L21)). | Обновлять статус по результату запроса и после возврата из настроек. При ошибке предлагать фотографию или ручной ввод. |
| 27 | **Код.** Подсказка VoiceOver обещает копирование, хотя первое нажатие по скрытому коду только раскрывает его ([`AccountRowView.swift:161–169,228–239`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Codes/AccountRowView.swift#L161)). У таймера значение находится на дочернем узле, проигнорированном родителем ([`LiveCyclePill.swift:67–69,100`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/DesignSystem/LiveCyclePill.swift#L67)). | Согласовать подсказку с текущим действием и перенести оставшееся время на доступный элемент. Проверить с VoiceOver. |
| 28 | **Расчёт из ресурсов.** В светлой теме контраст `CalmExpiring` на `CalmExpiringSurface` около 4,04 к 1, в тёмной около 6,14 к 1. Этой парой отображаются мелкие цифры оставшегося времени ([`AccountRowView.swift:251–258`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Codes/AccountRowView.swift#L251), `open2fa/Assets.xcassets/Colors`). | Затемнить текст светлого варианта до контраста хотя бы 4,5 к 1 и проверить повторно на итоговом фоне. |
| 29 | **Симулятор и ресурсы.** При экспорте одного аккаунта [на экране написано «1 accounts»](iphone-export.png). [`BackupWizardView.swift:72`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2fa/Views/Settings/BackupWizardView.swift#L72) использует общую строку для любого количества. В `open2fa/Locale/ru.lproj/Localizable.strings` 11 ключей повторяются, у пяти разные переводы, например строки 98 и 205. В английском словаре девять повторов. | Оставить один перевод на ключ и завести формы множественного числа. Проверить 1, 2, 5, 11, 21 и 22 на обоих языках. |

## Что изменить в архитектуре в первую очередь

1. **Развести операции над одной записью и импорт.** Из UI должны приходить ID и изменение поля. При конфликте версии редактор показывает новые данные и запрашивает решение. Для HOTP обеспечить монотонность в пределах одного секрета. В текущем импорте уже есть проверка исходного снимка, её можно использовать как образец для обычных правок.
2. **Объединить завершение входа.** Проверка поколения, состояния сцены и актуальности сессии должна находиться в одном месте, общем для пароля, биометрии, импорта и восстановления. Результат сохранения ключа для биометрии учитывать отдельно от результата записи хранилища.
3. **Свести состояние iCloud к одному источнику.** Различать «нужно подключить», «проверяется», «синхронизируется», «ожидается разбор конфликта» и «требуется продолжить замену». Формировать очередь отправки, текст настроек и баннеры по одному и тому же состоянию. Уже записанные конфликтные пакеты сохранять до разрешения.
4. **Сделать правила показа списка общими.** Обе раскладки должны одинаково различать отсутствие записей, невозможность расшифровки и пустой результат фильтра. Определять таймер по видимым аккаунтам, а право показывать скрытый код привязывать к конкретной записи.

## Как повторить проверки

Тесты выполнены на изолированной копии исходников. Все показанные аккаунты, пароли и ключи синтетические. В рабочие цели проекта эти файлы не добавлены.

- [ReviewTests.swift](ReviewTests.swift) содержит 14 дополнительных XCTest для `open2faTests`. Они формулируют ожидаемое безопасное поведение. На проверенной версии все 14 завершились с нарушением ожиданий, всего 16 проверок не прошли. Два из тестов зафиксировали по два нарушения. Встроенные тесты запускались отдельно.
- [ReviewCore.swift](ReviewCore.swift) содержит четыре примера на публичных интерфейсах пакета. Он печатает результаты преобразования URI, переноса счётчика, сравнения паролей и проверки размера файла. Размер меняется от запуска к запуску.
- Для XCTest в отдельной копии проекта поместить `ReviewTests.swift` в синхронизируемую папку `open2faTests/`. В схеме `open2fa` выбрать только `open2faTests/ReviewTests`. Тесты требуют Debug, тестовое окружение проекта и iOS Simulator. Для запуска через терминал из корня этой копии указать UDID в переменной `DEVICE_ID`.

```sh
xcodebuild -project open2fa.xcodeproj -scheme open2fa \
  -destination "platform=iOS Simulator,id=$DEVICE_ID" \
  -derivedDataPath "$(mktemp -d)" -parallel-testing-enabled NO \
  -only-testing:open2faTests/ReviewTests test
```

Команды запуска примеров пакета из корня проекта на проверенной конфигурации Xcode приведены ниже.

```sh
swift test --package-path Packages/Open2FACore
bin=Packages/Open2FACore/.build/debug
probe="$(mktemp -d)/ReviewCore"
xcrun swiftc -parse-as-library -I "$bin/Modules" docs/review-2026-12-12/ReviewCore.swift \
  "$bin"/Open2FACore.build/*.o "$bin"/CryptoSwift.build/*.o \
  "$bin"/CryptoSwiftResources.build/*.o -o "$probe"
"$probe"
```

## Результаты штатных проверок и границы ревью

Проверки выполнялись в Xcode 26.6 (17F113), симуляторы iOS и iPadOS 26.5. Первоначальный прогон UI на iPhone SE был прерван по лимиту времени. Незавершённые и упавшие сценарии запущены повторно без пересборки. В этой среде Xcode оставлял отдельные процессы при запуске в приостановленном состоянии. Для тестовых процессов в выделенных симуляторах выполнение возобновлялось вручную.

| Проверка | Результат |
|---|---|
| Open2FACore, `swift test` | 50 из 50 прошли |
| Приложение, схема `open2fa`, iPhone SE 3-го поколения | Пройдено 241 из 241 |
| Интерфейс iPad Pro 11″ (M4) | Тест навигации по боковой панели и открытия инспектора прошёл |
| Интерфейс iPhone SE 3-го поколения | 22 из 24 прошли с учётом повтора экспорта. Не прошли `testU1Onboarding` и `testU12ChangePassword` |
| Интерфейс iPhone 17 Pro Max | Все три повторённых теста прошли, включая создание и смену пароля и экспорт |
| Mac Catalyst | Универсальная Debug-сборка для arm64 и x86_64 с отключённой подписью прошла. Остались предупреждения о типе биометрии, неиспользуемом значении в деталях аккаунта и пути поиска MetalToolchain |

**Отдельная проблема UI-тестов на малом экране.** В [`Launch.swift:60–71,89–109`](https://github.com/AginSquash/open2fa/blob/a3cdda95dae9274a12920af64abe3a650f2d7364/open2faUITests/Support/Launch.swift#L60) вспомогательный метод сверяет центр поля с верхом клавиатуры и ищет подстроку в отладочном описании для проверки фокуса. На iPhone SE верх клавиатуры по данным XCTest находится на y = 451 pt, а панель Passwords занимает y = 407–451 pt. Центры обоих полей подтверждения оказываются внутри панели. При попытке ввода фокус остаётся в предыдущем поле. В результате тесты завершаются до отправки формы. [Смена пароля](iphone-password.png) и [создание пароля](iphone-onboarding.png).

В тесте стоит использовать переход «Далее» из предыдущего поля или прокрутку с учётом панели над клавиатурой, затем сверять длину введённого значения в целевом поле. В приложении стоит проверить прокрутку к полю подтверждения на маленьких экранах. Эти прогоны не доказывают, что со сменой пароля вручную есть проблема. Тест экспорта при первой попытке не дождался системной кнопки Save, при повторе на том же SE прошёл.

Живой обмен между двумя устройствами через iCloud, миграция пользовательского хранилища, реальная биометрия, работа камеры, передача через системный буфер между устройствами, VoiceOver и поведение окон на Mac не проверялись. Для облачных сценариев применялись тестовый шлюз, реальные модели хранения приложения и локально сформированные записи CloudKit.

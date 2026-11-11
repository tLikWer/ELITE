# Elite: диагностика прямых APNs-уведомлений

Проверка исходников: 2026-11-11. Пользователь сообщил: **TestFlight 13.1.1 (100020)**,
уведомлений нет и при заблокированном iPhone, и после смахивания Elite.
IPA и логи этого запуска Codemagic не предоставлены. Пользователь проверил свой my.telegram.org:
в Push credentials есть только **FCM и WNS**, раздела APNs/Push certificates нет. В Apple Developer
включён Push Notifications для Elite и создан свой `.p8` Sandbox & Production.
Это свидетельство пользователя о его аккаунте, не результат нашего просмотра авторизованного портала.
Подпись именно 100020 и полную причину отсутствия доставки пока нельзя считать проверенными.

## Возможна ли доставка без собственного сервера

[Telegram описывает](https://core.telegram.org/api/push-updates) прямую APNs-доставку:
приложение регистрирует токен, а Telegram отправляет push. Документация требует APNs-сертификаты
в application settings. **Это не подтверждает, что соответствующий интерфейс доступен сейчас**:
наблюдение пользователя показывает обратное для его аккаунта. Поддержка APNs в протоколе подтверждена;
доступный сегодня самостоятельный способ подключить собственные APNs credentials Elite — нет.

Исторически загрузка существовала: [обсуждение TDLib #421, 2018 год](https://github.com/tdlib/td/issues/421)
содержит ответ участника разработки levlam о формате сертификата с private key. Там указан адрес
`https://my.telegram.org/apps/apns_cert`. [Разработчик Nicegram сообщал о работающем пути в 2022 году](https://github.com/TelegramMessenger/Telegram-iOS/issues/178).
Эти старые свидетельства не доказывают доступность сервиса в 2026 году. При проверке исторического URL
без авторизации получена только страница входа; это не доказательство наличия формы после входа.
Нужна проверка ссылки в уже авторизованной вкладке пользователя либо ответ Telegram.
В [issue #1762](https://github.com/TelegramMessenger/Telegram-iOS/issues/1762) есть более поздние сообщения
пользователей об отсутствии push после загрузки сертификатов, но нет подтверждённого решения;
они также не доказывают полный запрет сторонних iOS-клиентов.

У отправителя должны быть действующие APNs credentials с правом отправки для Bundle ID Elite.
Создание `.p8` в Apple Developer не передаёт его Telegram. В
[`account.registerDevice`](https://core.telegram.org/method/account.registerDevice) нет полей
для `.p8`, Key ID или Team ID; `secret` — ключ шифрования уведомлений, не provider key Apple.
Публичная документация Telegram описывает сертификаты и не подтверждает self-service загрузку `.p8`.
Distribution-сертификат подписи IPA и ключ App Store Connect также не заменяют APNs credentials.

Публичного актуально подтверждённого альтернативного API/порядка загрузки `.p8` для произвольного
стороннего API ID в проверенных официальных материалах не найдено. Нельзя выдавать историческую форму
или предполагаемое ручное включение сотрудниками за работающую инструкцию.
Если настройки сертификата нет, нужен ответ Telegram о поддерживаемом подключении APNs для своего
API ID/Bundle ID. Такой ответ можно запросить в официальном репозитории; он не гарантирован и пока не получен.
Клиентская правка не может дать серверам Telegram отсутствующее право отправки.
Готовый сторонний push-сервис без источника событий Telegram эту задачу тоже не решит.
При недоступности подключения остаётся переход на официальный клиент; это не доставляет уведомления
в Elite и не является выполнением цели. Вторая пользовательская сессия для обхода не создаётся.
Наличие FCM в портале само по себе не подтверждает готовый маршрут Telegram → FCM → APNs:
необходимы совместимые credentials, формат видимого APNs payload и интеграция клиента.
Одна только передача `.p8` Firebase не является доказанным исправлением Elite; этот путь не внедрён.

Web Push type 10 требует endpoint push-службы и ключей Web Push. Он не превращает APNs-токен
нативного Elite в Web Push subscription и не устраняет необходимость подходящего отправителя APNs.
Relay/VPS/backend по решению пользователя не реализуются.

Для запроса разъяснения в [официальном репозитории Telegram-iOS](https://github.com/TelegramMessenger/Telegram-iOS/issues)
можно использовать следующий текст. Он подготовлен локально, никуда не отправлен:

> Is direct APNs delivery currently supported for newly registered third-party iOS API IDs?
> My API development page only exposes FCM and WNS push credentials, with no APNs certificate section.
> The app is an iOS fork, Elite, bundle ID org.elite.messenger.a9f47c2e6b10, TestFlight 13.1.1 (100020).
> Push Notifications is enabled in my Apple Developer account and I have my own APNs authentication key
> for Sandbox & Production. The client uses account.registerDevice with token_type=1.
> Please clarify the currently supported provider-credential onboarding procedure and whether the
> historical /apps/apns_cert certificate form is still supported for new applications. Is .p8 onboarding
> available, or are certificates required? No private keys or user session data are attached.

## Что установлено по исходникам 13.1.1

- Основа: `release-13.1.1`, commit `fb0e62ba8a147f0821da6aa63c09da7d79a10111`.
- `elite/project.json`: Bundle ID `org.elite.messenger.a9f47c2e6b10`;
  App Group `group.org.elite.messenger.a9f47c2e6b10`.
- `AppDelegate` вызывает `registerForRemoteNotifications`, принимает токен Apple и передаёт его
  через `apsNotificationToken` в `SharedAccountContext`.
- `RegisterNotificationToken.swift` отправляет `account.registerDevice`: type 1 для сообщений,
  type 9 для VoIP, токен в hex, `appSandbox`, существующий master notifications key и `otherUids`.
  Фильтрация аккаунтов/уведомлений, шифрование, NotificationService и обработка сообщений сохранены.
- Ранее результат RPC, включая `boolFalse`, превращался в `true`; большинство ошибок тоже
  возвращало `true`. Этот Bool использовался вызывающим кодом для решения об аннулировании токена,
  поэтому простая замена всех ошибок на `false` вызвала бы лишние запросы нового APNs-токена.
- Окружение выбиралось через `#if DEBUG`. Для обычной release/TestFlight-сборки это уже означало
  production; нет доказательства, что именно здесь была ошибка 100020.
- `ci/elite.py` использует собственный API ID из `elite_credentials`, отвергает известные official/sample
  ID, проверяет App Store provisioning и действительные entitlements через `codesign` после сборки.
  Публикация IPA допускается только после проверки production APNs, Bundle ID, App Group и расширений.
  Это проверка кода pipeline, не результат просмотра подписи неизвестного IPA 100020.

## Изменения клиента и CI

1. Результат регистрации стал явным: принят, аннулирован или ошибка. Только
   `TOKEN_WAS_INVALIDATED` запускает прежний механизм обновления APNs-токена.
2. Возвращённые клиенту временные RPC-ошибки повторяются с задержками 5/30/120 секунд;
   постоянные ошибки видны без бесконечного цикла. Существующие транспортные повторы и flood waits
   остаются в Network. Уход старого аккаунта/токена отменяет подписку и её повторы.
3. Повтор регистрации выполняется при входе приложения в foreground и раз в сутки, пока оно
   остаётся в foreground. Есть ручная команда. Поддержание процесса в фоне не требуется.
4. Три места выбора APNs-окружения используют одну переменную из provisioning,
   ту же, что `Telegram/BUILD` использует для entitlements. Она не является пользовательской настройкой:
   токен production нельзя сделать sandbox-токеном переключателем.
5. Настройки Elite → **Диагностика push**: сборка, Bundle ID, APNs environment, API ID,
   системное разрешение, экран блокировки, факт получения токена и ответы Telegram отдельно по аккаунтам.
   Статусы относятся к текущему запуску. «Telegram принял токен» не означает «уведомление доставлено».
6. Новый диагностический слой хранит токен только в памяти. Убрана прямая печать APNs-токена в
   AppDelegate; новые логи содержат код и ограниченный набор названий RPC-ошибок.
   Копирование токена выполняется только по нажатию: локальный clipboard с истечением через 5 минут.
   Это не аудит всего существующего verbose-логирования upstream.
7. `verification.json` дополнен фактическими данными подписанной сборки и SHA-256 IPA;
   API ID в этом отчёте берётся из конфигурации сборки и явно помечен `from_configuration`.
   Флаг `telegram_push_delivery_tested` остаётся `false`: проверка подписи не доказывает доставку.

APNs provider keys не добавляются ни в приложение, ни в Git. Настройки Devices/Custom и остальные
изменения Elite сохранены. Для этих правок нужна новая сборка; установленная 100020 не меняется.

## Где взять артефакты сборки 100020 в Codemagic

1. Открыть Codemagic → Builds, выбрать запуск приложения Elite с workflow
   **Elite - signed iOS IPA (Bazel)**, соответствующий TestFlight 13.1.1 (100020).
   Номер запуска Codemagic может отличаться от CFBundleVersion: проверять `build-metadata.json`.
2. На странице запуска открыть **Artifacts** и скачать `Elite.ipa` и архив дополнительных артефактов
   вида `…_artifacts.zip`. В нём искать `build-metadata.json`, `verification.json`, `build.log`.
   Эти файлы уже перечислены в `codemagic.yaml`. В старом verification.json новых полей ещё не будет.
3. Если нужный артефакт отсутствует, раскрыть лог шага
   **Validate signing, build full Bazel target, verify IPA and clean secrets** на странице этого запуска.
   Нужны результаты проверки профилей/подписи и номер сборки, не значения секретных переменных.
4. Сохранить файлы локально вне Git и указать их путь. Не публиковать IPA и credential-файлы.

Расположение подтверждается документацией Codemagic:
[IPA в Artifacts](https://help.codemagic.io/articles/8626788148-how-do-i-find-the-ipa-file-after-a-successful-build),
[дополнительные артефакты объединяются в ZIP](https://docs.codemagic.io/yaml-basic-configuration/yaml-getting-started/#artifacts).
Codemagic содержит логи сборки, а не runtime-логи установленного iPhone и не логи APNs-отправителя Telegram.

## Реальная проверка без VPS

1. Для **того API ID**, который использован сборкой, проверить историческую ссылку выше без загрузки
   ключей. Если формы нет — запросить у Telegram актуальный поддерживаемый способ подключения.
   До подтверждения такого способа не создавать фиктивную конфигурацию и не считать следующий
   выпуск исправлением доставки. `.p8` не вставлять в поля FCM/WNS или сертификата.
2. После полной сборки открыть диагностику на iPhone: production, правильный Bundle ID, полученный
   APNs-токен, разрешение iOS и экран блокировки. При необходимости открыть настройки уведомлений iOS.
   Проверить Focus/расписание доставки и mute нужного чата; не менять их без желания пользователя.
3. В [Apple Push Notification Console](https://icloud.developer.apple.com/dashboard) под своей командой
   выбрать Bundle ID Elite, **production**, device token из Elite, тип `alert`, priority `10` и отправить:

   ```json
   {"aps":{"alert":{"title":"Elite APNs test","body":"Проверка доставки Apple"},"sound":"default"}}
   ```

   Для production Apple требует роль Admin. Здесь намеренно нет `mutable-content`: сначала проверяется
   базовый видимый alert, отдельно от расшифровки Telegram в NotificationService.
   [Документация консоли](https://developer.apple.com/documentation/usernotifications/testing-notifications-using-the-push-notification-console).
   Подробный Delivery Log доступен только для development; не обещать его для TestFlight.
4. Убедиться на экране iPhone, что тест действительно появился после блокировки. Успешный ответ APNs
   сам по себе ещё не означает появление баннера. Затем повторить после смахивания Elite.
5. Попросить контакт прислать новое сообщение в незаглушённый чат: Elite сначала в фоне и iPhone
   заблокирован, затем отдельный опыт после смахивания. Зафиксировать время/результат; проверить текст,
   превью и переход в правильный чат. Локальные уведомления и симулятор не заменяют этот тест.
6. Если Apple alert приходит, а сообщения Telegram нет, проверять регистрацию Telegram,
   provider-настройку и NotificationService. Если не приходит и alert Apple — сначала APNs token/topic,
   окружение, entitlement, доступность устройства и разрешения iOS.

TestFlight использует [production APNs](https://developer.apple.com/documentation/bundleresources/entitlements/aps-environment).
Provider-отправка требует credentials и правильный topic:
[Sending notification requests to APNs](https://developer.apple.com/documentation/usernotifications/sending-notification-requests-to-apns).

## Проверки этой правки и пределы результата

- 86/86 portable Python tests прошли. Проверка release pipeline включает отказ при sandbox-entitlement
  или чужом signed application-identifier. Это синтетические unit fixtures, не реальный подписанный IPA.
- 46/46 тестов `build-system/Make/tests` прошли.
- `ci/elite.py validate`, Postbox import audit и `git diff --check` прошли на Windows.
- Добавлены native-тесты реальной SwiftSignalKit-цепочки: boolFalse, постоянные ошибки, invalidation,
  transient recovery, предел повторов, отмена и изоляция диагностик аккаунтов. Runner на этой машине
  ответил **NOT RUN: native Elite tests require macOS and Xcode**. Прохождение не заявляется.
- Полная iOS-сборка, Swift/UIKit typecheck, simulator recording, подпись IPA 100020 и фактическая
  доставка APNs/Telegram **не проверены**. Авторизованного доступа к my.telegram.org нет;
  отсутствие APNs-раздела в аккаунте подтверждено пользователем.
- Push-relay, сервер, вторая пользовательская сессия, чужие APNs-ключи не используются.

До записи UI ожидается: обычный список Telegram в светлой/тёмной теме, длинные Bundle ID и ошибки
читаются без обрезки, статус обновляется без прыжка прокрутки, копирование подтверждается штатным
диалогом; токен не показывается в строке списка. Записать открытие/закрытие экрана, обновление статуса
и диалог копирования через `simctl io recordVideo`, разобрать `tools/animation_sheet.py` и проверить
кадры согласно AGENTS.md. Кадров сейчас нет, визуальная проверка не заявляется.

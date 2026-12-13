# Elite for iOS

Сборки GitHub Actions: [Bazel IPA / TestFlight](elite/GITHUB_ACTIONS.md). Проверки кода запускаются при push в `elite`; подписанная iOS-сборка — вручную через Actions → **Elite iOS - Bazel IPA**.

Elite — неофициальный клиент Telegram API на основе **официального Telegram-iOS 13.5**. Авторизация, чаты, группы, каналы, медиа, звонки и шесть iOS-расширений используют исходную реализацию Telegram. Добавлены описанные ниже настройки Elite. Backend и заглушки не добавлены.

Это подготовленный исходный проект, **не проверенный на iPhone бинарник**. На Windows iOS/IPA не собирается. Результаты проверок: [elite/VERIFICATION.md](elite/VERIFICATION.md).

## Изменения

- **Меню соо:** копирование текстовой подписи автора поста и экран **Metadata** с JSON доступных клиенту данных. Сняты локальные запреты копирования, сохранения обычных медиа и скриншотов из-за защиты чата/канала. Серверные права и таймеры медиа остаются. Подробности и оставшиеся проверки: [elite/MESSAGE_MENU.md](elite/MESSAGE_MENU.md).

- **Devices → текущее устройство → Моё устройство:** выбор модели и Custom для модели, версии системы, версии приложения и передаваемых языковых кодов. Настройки отдельные для аккаунтов, с сохранением и сбросом на автоматические значения. Возможности и проверка: [elite/DEVICES.md](elite/DEVICES.md).

- **Инструменты Elite:** история правок/удалённых текстов, фильтры фраз, пять вариантов обработки видео, экспорт PNG/JPEG/PDF/TXT, очистка ссылок и остановка после голосового. Настройки и архив раздельные для аккаунтов. Вход через настройки или меню сообщения. Возможности, ограничения и сценарии проверки: [elite/TOOLS.md](elite/TOOLS.md).
- **Дополнительно:** отправка после нового сообщения собеседника (локальная очередь), выбор режима следующей отправки, настраиваемые локальные аватарки, избранные стикеры/GIF без клиентского ограничения количества и доступные иконки приложения без проверки Premium. Быстрый вход — долгое нажатие на аватарку в чате. Серверные квоты остаются; границы и проверка описаны в [elite/TOOLS.md](elite/TOOLS.md).

- Название iOS-приложения и расширений: **Elite**. Внутренние имена Bazel-целей, модулей и `Telegram.app` сохранены для совместимости.
- Bundle ID: `org.elite.messenger.a9f47c2e6b10`. Для обновлений существующего приложения в App Store Connect сохраняйте этот ID и соответствующие профили.
- Собственная иконка E, включая 12 вариантов выбора иконки и Watch. На первом intro-экране есть указание на Telegram API. Это необходимые отличия по [условиям Telegram](https://core.telegram.org/api/terms).
- Сборка через официальный `build-system/Make/Make.py` → Bazel, безопасная подготовка credentials, проверка профилей и подписанного IPA.
- Убран лимит 3/4 подключённых аккаунтов; добавление аккаунта доступно на главном экране настроек. Ограничения входа Telegram и ресурсы устройства остаются.
- В настройках каждого аккаунта доступны «Не отправлять прочтение» (изначально включено), «Моя активность». «Подтверждать звонки» находится в быстрых настройках «Инструменты Elite» в чате. Подробности, ограничения и проверки на устройстве описаны в [elite/READ_RECEIPTS.md](elite/READ_RECEIPTS.md). Подавление прочтения и активности противоречит пункту 1.4 условий Telegram API; соответствие этим условиям не заявляется.
- Две относительные ссылки submodule заменены официальными абсолютными URL для работы в вашем GitHub-репозитории.
- Унаследованные GitHub/GitLab workflow с автопубликацией сохранены в `elite/upstream-ci/*.disabled`, чтобы ваш push не запускал чужую схему выпуска.

## Основа и инструменты

| Параметр | Значение |
|---|---|
| Upstream | https://github.com/TelegramMessenger/Telegram-iOS |
| Тег | `release-13.5` |
| Commit | `4334a025cfdfcbf10ed5d98d5f07914797e7c19f` |
| Xcode / Bazel | `27.1` / `9.2.0`, SHA256 Bazel из `versions.json` |
| Codemagic | Apple Silicon `mac_mini_m4`, macOS 27 |
| Минимальная iOS | `15.0` |
| Локальная ветка | `elite` |

Проект использует 14 Git-подмодулей. Проверка сборки сверяет их ревизии с указанным официальным коммитом. Остальные **macOS toolchains и Bazel archives** скачиваются в CI по upstream `MODULE.bazel` / `MODULE.bazel.lock`; они не выдаются за установленные на Windows. Проверки Xcode/Bazel не обходятся. [Образ Xcode 27.1](https://docs.codemagic.io/specs-macos/xcode-27-1/) проверен по документации Codemagic.

## 1. Ваши Telegram и Apple данные

1. Получите свои `api_id` и `api_hash` в [my.telegram.org → API development tools](https://my.telegram.org/apps). Значения из upstream `appstore-configuration.json` и sample profiles сохранены для истории, но **Elite CI их не читает**.
2. Нужны Apple Developer Program и ваш Team ID.
3. Зарегистрируйте App IDs, общий App Group и iCloud из [elite/SIGNING.md](elite/SIGNING.md). Создайте **семь App Store distribution provisioning profiles**, подписываемых одним вашим Apple Distribution сертификатом.
4. Подготовьте `.p12` с сертификатом **и приватным ключом** и его пароль. Можно создать/скачать сертификат через интеграцию Codemagic с Apple Developer Portal. Один `.cer` без ключа не подходит.
5. Создайте приложение **Elite** в App Store Connect с выбранным Bundle ID. Запишите его **числовой Apple ID** (не адрес Apple ID и не Team ID).
6. Проверьте доступность подключения APNs на стороне Telegram по [elite/SIGNING.md](elite/SIGNING.md). Это отдельно от подписи IPA; в аккаунте владельца Elite сейчас нет APNs-раздела, работающий способ подключения ещё не подтверждён.

## 2. GitHub

Git-история Telegram сохранена. Официальный remote переименован в `upstream`. Добавьте свой `origin` и отправьте ветку сами:

```powershell
git remote add origin https://github.com/YOUR_ACCOUNT/Elite-iOS.git
git push -u origin elite
```

Эти команды здесь не выполнялись. В Codemagic выберите ветку `elite`. Для GPL-распространения предоставьте получателям соответствующий исходный код с изменениями; удобно использовать публичный GitHub-репозиторий. Секреты исключены из Git.

Для нового checkout: `git -c core.longpaths=true clone --recursive -j4 YOUR_REPO_URL`. Если старый Git for Windows остановит clone из-за автоматически созданного Git LFS `post-checkout` hook, проверьте его содержимое и повторите `git submodule update --init --recursive -j4` в уже созданном checkout. Не отключайте глобально защиту hooks.

## 3. Codemagic

Подключите репозиторий как native iOS / YAML application. Создайте environment group **`elite_credentials`**, доступную приложению. Секреты отметьте **Secure**.

| Переменная | Значение |
|---|---|
| `TELEGRAM_API_ID` | Ваш Telegram API ID |
| `TELEGRAM_API_HASH` | Ваш API Hash, Secure |
| `APPLE_TEAM_ID` | Ваш Team ID, 10 символов |
| `APP_STORE_APPLE_ID` | Числовой ID приложения Elite в App Store Connect |
| `ELITE_P12_BASE64` | Base64 вашего Distribution P12, Secure |
| `ELITE_P12_PASSWORD` | Пароль P12, Secure; пустой только для реально незашифрованного P12 |
| `ELITE_PROFILES_ZIP_BASE64` | Base64 ZIP с семью `.mobileprovision` в корне, Secure |
| `ELITE_BUILD_NUMBER` | Необязательно: явный новый номер сборки |
| `ELITE_PREMIUM_PRODUCT_ID` | Необязательно: ваш реальный согласованный StoreKit product ID; по умолчанию пусто |

Подготовка Base64 на Windows без печати секретов:

```powershell
.\ci\prepare-secrets.ps1 -Certificate C:\Signing\Elite.p12 -ProfilesDirectory C:\Signing\Profiles
```

Скопируйте содержимое созданных `elite-private/upload/ELITE_P12_BASE64.txt` и `ELITE_PROFILES_ZIP_BASE64.txt` в Secure variables. Пароль вводится отдельно. После переноса удалите временные файлы; папка исключена из Git.

Вручную запустите **`elite-ios`**. Workflow проверит инструменты и исходники, выполнит переносимые тесты и `PostboxImportCheck`, проверит семь профилей, импортирует сертификат, вызовет официальный `Make.py build --configuration=release_arm64` и проверит полученный подписанный IPA. Основное приложение не собирается Flutter/CocoaPods/обычным Xcode archive. Bazel сразу создаёт IPA; повторный export через Xcode не нужен.

Релиз создаёт `Elite.ipa`, `Elite.DSYMs.zip`, `build-metadata.json`, `verification.json` и фильтрованный `build.log`. Между запусками сохраняется только зашифрованный кэш Bazel. При выходе скрипт удаляет локальный кэш и временные файлы подписи. При принудительной остановке машины этот шаг может не выполниться. API Hash необходим клиенту и может быть извлечён из IPA.

Номер сборки задаётся суммой `ELITE_BUILD_NUMBER_OFFSET` и `PROJECT_BUILD_NUMBER` либо явно через `ELITE_BUILD_NUMBER`. При смене аккаунта проверьте, что номер будет выше последнего в App Store Connect.

По умолчанию этап `TestFlight` выполняет полную сборку. Если сборка с пустым кэшем не уложилась в 120 минут, выберите в том же приложении, ветке и процессе `elite-ios` два этапа по очереди.

1. `PrepareDependencies` компилирует для iOS библиотеки TelegramCore, WebRTC, FFmpeg и виджетов. Дождитесь успешного сохранения кэша. Этот этап не создаёт IPA.
2. `TestFlightFromCache` требует восстановить зашифрованный кэш и останавливается до компиляции при его отсутствии. После восстановления Bazel собирает полное приложение. Только проверенный IPA попадает в App Store Connect.

## 4. Личный TestFlight через Codemagic

В рабочем YAML уже настроены загрузка в App Store Connect и ваша integration `SavdoGO`. Автоматических triggers нет: сборки запускаете вручную. Загрузка выполняется после успешной проверки IPA.

Текущая конфигурация:

```yaml
integrations:
  app_store_connect: SavdoGO
publishing:
  app_store_connect:
    auth: integration
    submit_to_testflight: false
    submit_to_app_store: false
```

`submit_to_testflight` в Codemagic означает отправку на **Beta App Review для внешнего тестирования**, а не саму загрузку IPA. Значение `false` сохраняет загрузку, но не отправляет личный клиент на эту проверку. Для установки себе откройте App Store Connect → Elite → TestFlight → Internal Testing, добавьте свой аккаунт в группу и выберите обработанную сборку; при необходимости ответьте на вопросы export compliance. Для новых сборок можно включить автоматическое распределение внутри этой группы.

Если IPA уже обработан, а post-processing остановился из-за отсутствующих First Name / Last Name / Phone / Email для Beta App Review, повторно собирать или загружать этот IPA ради внутреннего тестирования не требуется. При переходе к внешним тестерам заполните реальные Beta App Review Information и остальную запрошенную Apple информацию, затем отдельно включите отправку на review.

Описание параметра: [Codemagic](https://docs.codemagic.io/yaml-publishing/app-store-connect/). Работа с внутренними группами: [Apple](https://developer.apple.com/help/app-store-connect/test-a-beta-version/add-internal-testers/).

## Ограничения стороннего клиента

- Реальную авторизацию, звонки, медиа и push нужно проверить на iPhone. Способ выдачи кода входа выбирает Telegram; код авторизации сохранён.
- Push/звонки в фоне требуют регистрации ваших APNs/VoIP credentials у Telegram, а не только production entitlement. Без этого уведомления как в официальном приложении не гарантированы.
- Разбор TestFlight 13.1.1 (100020), клиентская диагностика и получение артефактов Codemagic: [elite/PUSH_DIAGNOSTICS.md](elite/PUSH_DIAGNOSTICS.md).
- Upstream ограничивает права на `t.me`/`telegram.me`, специальные PushKit/CarPlay/filtering/background GPU entitlements, Apple Sign-In и Apple Pay merchant IDs своими Bundle IDs. Elite не присваивает чужие права. Нужны разрешения Apple/Telegram; для Universal Links — участие владельца домена. Исходные схемы `tg://`/`telegram://` сохранены, но при двух клиентах выбор обработчика зависит от iOS. Для собственных переходов добавлена уникальная схема из `elite/project.json`.
- Код Premium, Stars и платежей сохранён. Официальные StoreKit products и merchant credentials не принадлежат вашему приложению. Произвольный собственный product ID не даёт интеграции с Telegram billing; покупки требуют отдельного согласования и проверки. Заглушки не используются.
- Watch исходники сохранены; как в upstream, отдельный Watch app по умолчанию не встроен. Для него задайте `embed_watch_app: true` в `elite/project.json` и добавьте восьмой профиль `.watchkitapp`. Официальный wrapper использует ваши API credentials. Watch-сборка не проверена на Windows.
- Визуальная работа Icon Composer/intro после изменения брендинга и анимации на устройстве ещё не проверены. Полное равенство возможностей официальной сборке нельзя обещать только по исходному коду.

## Лицензии и источники

[LICENSE](LICENSE), [NOTICE.md](NOTICE.md), [README.upstream.md](README.upstream.md). Сохранены лицензии библиотек и история авторства. Изменения Elite датированы 2026-10-26. При распространении укажите неофициальный характер клиента и Telegram API, предоставьте соответствующий исходный код без секретов.

[Официальная сборка](https://github.com/TelegramMessenger/Telegram-iOS/tree/release-13.5), [API Terms](https://core.telegram.org/api/terms), [API ID](https://core.telegram.org/api/obtaining_api_id), [push](https://core.telegram.org/api/push-updates), [Codemagic signing](https://docs.codemagic.io/yaml-code-signing/alternative-code-signing-methods/), [Codemagic TestFlight](https://docs.codemagic.io/yaml-publishing/app-store-connect/).

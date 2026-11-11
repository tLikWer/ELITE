import AccountContext
import Foundation
import SwiftSignalKit
import TelegramCore
import UIKit
import UserNotifications

/// This screen reports registration, not proof that Telegram delivered a notification.
final class ElitePushDiagnosticsController: EliteListController {
    private var disposable: Disposable?
    private var notificationSettings: UNNotificationSettings?
    private var lastRefresh = Date.distantPast

    init(context: AccountContext) {
        super.init(context: context, title: eliteText(context, "Диагностика push", "Push diagnostics"))
        self.disposable = (ElitePushDiagnostics.shared.updates |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.reloadEntries()
        })
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.disposable?.dispose() }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        self.readNotificationSettings()
    }

    private func readNotificationSettings() {
        UNUserNotificationCenter.current().getNotificationSettings { [weak self] settings in
            DispatchQueue.main.async { [weak self] in
                self?.notificationSettings = settings
                self?.reloadEntries()
            }
        }
    }

    private func authorizationDescription() -> String {
        guard let settings = self.notificationSettings else { return self.l("Проверка…", "Checking…") }
        switch settings.authorizationStatus {
        case .notDetermined: return self.l("Разрешение ещё не запрошено", "Permission not requested yet")
        case .denied: return self.l("Запрещены в iOS", "Denied in iOS")
        case .authorized: return self.l("Разрешены", "Allowed")
        case .provisional: return self.l("Тихая доставка", "Quiet delivery")
        case .ephemeral: return self.l("Временное разрешение", "Temporary permission")
        @unknown default: return self.l("Неизвестно", "Unknown")
        }
    }

    private func registrationDescription(_ registration: ElitePushDiagnostics.Registration?) -> String {
        guard let registration else { return self.l("Нет попытки в этом запуске", "No attempt in this app run") }
        let status: String
        switch registration.result {
        case .registered?: status = self.l("Telegram принял токен", "Telegram accepted the token")
        case .invalidated?: status = self.l("Telegram аннулировал токен", "Telegram invalidated the token")
        case let .failed(code, reason)?: status = "\(self.l("Ошибка", "Error")): \(code) · \(reason)"
        case nil: status = self.l("Ожидание ответа Telegram…", "Waiting for Telegram…")
        }
        let time = DateFormatter.localizedString(from: registration.updatedAt, dateStyle: .short, timeStyle: .medium)
        return "\(status)\n\(registration.sandbox ? "sandbox" : "production") · \(time)"
    }

    override func sections() -> [[EliteRow]] {
        let snapshot = ElitePushDiagnostics.shared.snapshot
        let bundle = Bundle.main
        let version = bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        let build = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
        let tokenState: String
        if let code = snapshot.appleErrorCode {
            tokenState = self.l("Ошибка регистрации в Apple", "Apple registration error") + " (\(code))"
        } else if let token = snapshot.deviceToken {
            tokenState = self.l("Получен от Apple", "Received from Apple") + " · \(token.count) bytes"
        } else {
            tokenState = self.l("Ещё не получен в этом запуске", "Not received in this app run yet")
        }
        var appleRows: [EliteRow] = [
            .header("Apple APNs"),
            .action(self.l("Разрешение iOS", "iOS permission"), self.authorizationDescription(), nil),
            .action(self.l("APNs-токен", "APNs token"), tokenState, nil)
        ]
        if let settings = self.notificationSettings {
            appleRows.append(.action(self.l("Экран блокировки", "Lock screen"), settings.lockScreenSetting == .enabled ? self.l("Включён", "Enabled") : self.l("Выключен или недоступен", "Disabled or unavailable"), nil))
        }
        if snapshot.deviceToken != nil {
            appleRows.append(.action(self.l("Копировать APNs-токен", "Copy APNs token"), self.l("Для теста в Apple Push Notification Console", "For a test in Apple Push Notification Console"), { [weak self] in
                guard let self, let token = ElitePushDiagnostics.shared.snapshot.deviceToken else { return }
                let value = token.map { String(format: "%02x", $0) }.joined()
                UIPasteboard.general.setItems([["public.utf8-plain-text": value]], options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(300)])
                eliteAlert(self, context: self.context, title: self.l("Токен скопирован", "Token copied"), text: self.l("Только на этом устройстве, на 5 минут. Не публикуйте его.", "On this device only, for 5 minutes. Do not publish it."))
            }))
        }
        let accountKey = "\(self.context.account.id.int64)"
        return [
            [.header(self.l("Эта сборка", "This build")),
             .action("Elite", "\(version) (\(build))", nil),
             .action("Bundle ID", bundle.bundleIdentifier ?? "?", nil),
             .action(self.l("Окружение профиля APNs", "APNs profile environment"), snapshot.environment, nil),
             .action("Telegram API ID", "\(snapshot.apiId)", nil)],
            appleRows,
            [.header("Telegram"),
             .action(self.l("Сообщения · type 1", "Messages · type 1"), self.registrationDescription(snapshot.registrations[accountKey + ":1"]), nil),
             .action(self.l("Звонки · type 9", "Calls · type 9"), self.registrationDescription(snapshot.registrations[accountKey + ":9"]), nil),
             .info(self.l("Принятый токен ещё не подтверждает доставку. Для проверки нужно новое сообщение при заблокированном iPhone. Отображаются попытки текущего запуска приложения.", "An accepted token does not confirm delivery. Test with a new message while the iPhone is locked. Attempts shown are from this app run."))],
            [.action(self.l("Повторить регистрацию", "Retry registration"), "", { [weak self] in
                guard let self, Date().timeIntervalSince(self.lastRefresh) >= 10 else { return }
                self.lastRefresh = Date()
                UIApplication.shared.registerForRemoteNotifications()
                ElitePushDiagnostics.shared.requestRefresh()
                self.readNotificationSettings()
             }),
             .action(self.l("Настройки уведомлений iOS", "iOS notification settings"), "", { [weak self] in
                self?.context.sharedContext.applicationBindings.openSettings()
             })]
        ]
    }
}

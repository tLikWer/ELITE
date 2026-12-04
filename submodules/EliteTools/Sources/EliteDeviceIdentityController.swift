import AccountContext
import Display
import Foundation
import ItemListUI
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import UIKit

public func eliteDeviceIdentityController(context: AccountContext, updated: @escaping () -> Void, showSession: @escaping () -> Void) -> ViewController {
    return EliteDeviceIdentityController(sharedContext: context.sharedContext, network: context.account.network, initial: context.account.network.eliteSettings.deviceIdentity, updated: updated, showSession: showSession)
}

public func eliteDeviceIdentityController(sharedContext: SharedAccountContext, account: UnauthorizedAccount) -> ViewController {
    return EliteDeviceIdentityController(sharedContext: sharedContext, network: account.network, initial: account.network.eliteSettings.deviceIdentityForLogin(), updated: {}, showSession: nil)
}

private func deviceFieldTitle(_ context: SharedAccountContext, _ field: EliteDeviceIdentity.Field) -> String {
    switch field {
    case .deviceModel: return eliteText(context, "Модель устройства", "Device model")
    case .systemVersion: return eliteText(context, "Версия системы", "System version")
    case .appVersion: return eliteText(context, "Версия приложения", "App version")
    case .systemLangCode: return eliteText(context, "Язык системы", "System language")
    case .langCode: return eliteText(context, "Язык соединения", "Connection language")
    }
}

private final class EliteDeviceIdentityController: EliteSharedListController {
    private var draft: EliteDeviceIdentity
    private var saved: EliteDeviceIdentity
    private let updated: () -> Void
    private let showSession: (() -> Void)?
    private let network: Network
    private let request = MetaDisposable()
    private var saving = false
    private var didSave = false
    private var resetRequested = false

    init(sharedContext: SharedAccountContext, network: Network, initial: EliteDeviceIdentity, updated: @escaping () -> Void, showSession: (() -> Void)?) {
        self.network = network
        self.draft = initial
        self.saved = initial
        self.updated = updated
        self.showSession = showSession
        super.init(listContext: sharedContext, title: eliteText(sharedContext, "Устройство", "Edit Device"))
        self.attemptNavigation = { [weak self] _ in self?.saving != true }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { self.request.dispose() }

    override func viewDidLoad() {
        super.viewDidLoad()
        self.view.accessibilityIdentifier = "Elite.DeviceEditor"
    }

    override func navigationAction() -> ItemListNavigationButton? {
        return ItemListNavigationButton(content: .text(self.l("Сохранить", "Save")), style: .bold, enabled: !self.saving && (self.draft != self.saved || self.resetRequested), action: { [weak self] in
            self?.save()
        })
    }

    override func sections() -> [[EliteRow]] {
        let automatic = self.network.eliteAutomaticDeviceIdentity
        var sections: [[EliteRow]] = []
        for (index, field) in EliteDeviceIdentity.Field.allCases.enumerated() {
            let title = deviceFieldTitle(self.listContext, field)
            let current = self.draft.value(for: field) ?? self.l("Автоматически", "Automatic") + " · " + (automatic.value(for: field) ?? "—")
            let random = self.saving ? nil : self.l("Случайно", "Random")
            sections.append([
                .custom { [weak self] data in
                    ItemListSectionHeaderItem(presentationData: data, text: title, actionText: random, action: { [weak self] in
                        guard let self, !self.saving else { return }
                        self.draft.randomize(field, automatic: automatic.value(for: field))
                        self.draftDidChange()
                    }, sectionId: ItemListSectionId(index))
                },
                .action(current, "", { [weak self] in
                    guard let self, !self.saving else { return }
                    self.push(EliteDeviceFieldController(sharedContext: self.listContext, field: field, value: self.draft.value(for: field), automatic: automatic.value(for: field), selected: { [weak self] value in
                        guard let self else { return }
                        self.draft.set(value ?? "", for: field)
                        self.draftDidChange()
                    }))
                })
            ])
        }
        var fields: [EliteRow] = []
        if let previous = self.network.eliteSettings.legacyDeviceIdentityDraft {
            fields.append(.info(self.l("Для восстановления соединения включены автоматические данные. Предыдущие Custom-значения сохранены как черновик.", "Automatic details are active to recover the connection. Previous custom values are retained as a draft.")))
            fields.append(.action(self.l("Открыть предыдущий черновик", "Open previous draft"), "", { [weak self] in
                guard let self, !self.saving else { return }
                self.draft = previous
                self.resetRequested = false
                self.didSave = false
                self.reloadEntries()
            }))
        }
        if self.saving {
            fields.append(.info(self.l("Проверка соединения с новыми данными… До 20 секунд. При ошибке вернутся прежние значения.", "Checking the connection with these details… Up to 20 seconds. A failure restores the previous values.")))
        }
        if self.didSave {
            fields.append(.info(self.l("Сохранено. Список устройств Telegram может обновиться с задержкой.", "Saved. Telegram’s device list may take time to update.")))
        }
        if !fields.isEmpty { sections.append(fields) }
        sections.append([
            .action(self.l("Сбросить всё на автоматическое", "Reset all to automatic"), "", { [weak self] in
                guard let self, !self.saving else { return }
                self.draft = EliteDeviceIdentity()
                self.resetRequested = true
                self.didSave = false
                self.reloadEntries()
            }),
            .info(self.l("Сброс также нужно сохранить. Выход без сохранения отменяет изменения.", "Save to apply the reset. Leaving without saving discards changes."))
        ])
        if let showSession = self.showSession {
            sections.append([
            .action(self.l("Сведения о сессии Telegram", "Telegram session details"), "", showSession),
            .info(self.l(
                "IP, страна, регион, время входа, название приложения и платформа в списке сессий приходят от Telegram. Здесь меняются передаваемые данные устройства. Реальная система, версия установленного приложения и язык интерфейса остаются прежними.",
                "Telegram supplies the session's IP, country, region, login time, app name and platform. These settings change the device details sent to Telegram. They do not change the actual OS, installed app version or interface language."
            ))
            ])
        }
        return sections
    }

    private func draftDidChange() {
        self.resetRequested = false
        self.didSave = false
        self.reloadEntries()
    }

    private func save() {
        guard !self.saving, self.draft != self.saved || self.resetRequested else { return }
        self.saving = true
        let value = self.draft
        self.reloadEntries()
        self.request.set((self.network.updateEliteDeviceIdentity(value)
        |> deliverOnMainQueue).start(next: { [weak self] result in
            guard let self else { return }
            self.saving = false
            switch result {
            case .saved:
                self.saved = value
                self.resetRequested = false
                self.didSave = true
                if self.showSession == nil {
                    (self.navigationController as? NavigationController)?.filterController(self, animated: true)
                }
            case .restored:
                self.didSave = false
                eliteAlert(self, sharedContext: self.listContext, title: self.l("Изменения не применены", "Changes not applied"), text: self.l("Не удалось подтвердить или сохранить данные устройства. Предыдущие настройки восстановлены. Можно повторить попытку.", "Couldn’t verify or save these device details. Your previous settings were restored. You can try again."))
            }
            self.updated()
            self.reloadEntries()
        }))
    }
}

private final class EliteDeviceFieldController: EliteSharedListController {
    private let field: EliteDeviceIdentity.Field
    private let automatic: String?
    private let selected: (String?) -> Void
    private var text: String

    init(sharedContext: SharedAccountContext, field: EliteDeviceIdentity.Field, value: String?, automatic: String?, selected: @escaping (String?) -> Void) {
        self.field = field
        self.automatic = automatic
        self.selected = selected
        self.text = value ?? ""
        super.init(listContext: sharedContext, title: deviceFieldTitle(sharedContext, field))
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private var valid: Bool {
        var value = EliteDeviceIdentity()
        return value.set(self.text, for: self.field)
    }

    override func navigationAction() -> ItemListNavigationButton? {
        return ItemListNavigationButton(content: .text(self.l("Готово", "Done")), style: .bold, enabled: self.valid, action: { [weak self] in
            guard let self, self.valid else { return }
            var value = EliteDeviceIdentity()
            value.set(self.text, for: self.field)
            self.selected(value.value(for: self.field))
            (self.navigationController as? NavigationController)?.filterController(self, animated: true)
        })
    }

    override func sections() -> [[EliteRow]] {
        let selected = self.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let automatic = self.l("Автоматически", "Automatic") + " · " + (self.automatic ?? "—")
        let hint: String
        if self.field == .systemLangCode {
            hint = self.l("Код языка: ru, en, uz или en-US. Язык iOS не меняется.", "Language code: ru, en, uz or en-US. This does not change the iOS language.")
        } else if self.field == .langCode {
            hint = self.l("Код языка или имя языкового пакета: ru, en, uz. Язык интерфейса не меняется.", "Language code or language pack name: ru, en, uz. This does not change the interface language.")
        } else if self.field == .systemVersion || self.field == .appVersion {
            hint = self.l("Версия от 1, например 18.2.", "Enter a version of 1 or higher, such as 18.2.")
        } else {
            hint = self.l("До 128 символов и 256 байт UTF-8, без переносов строк. Можно ввести своё значение или выбрать ниже.", "Up to 128 characters and 256 UTF-8 bytes, without line breaks. Enter your own value or choose below.")
        }
        var sections: [[EliteRow]] = [[
            .check(automatic, selected.isEmpty, { [weak self] in
                self?.text = ""
                self?.reloadEntries()
            })
        ], [
            .header(self.l("Своё значение", "Custom")),
            .input(self.l("Своё значение", "Custom value"), self.text, { [weak self] text in
                self?.text = text
                self?.reloadEntries()
            }),
            .info(self.valid ? hint : self.l("Некорректное значение. ", "Invalid value. ") + hint)
        ]]
        let presets = EliteDeviceIdentity.presets(for: self.field, automatic: self.automatic)
        if !presets.isEmpty {
            sections.append([.header(self.l("Выбрать значение", "Choose a value"))] + presets.map { preset in
                .check(preset, selected == preset, { [weak self] in
                    self?.text = preset
                    self?.reloadEntries()
                })
            })
        }
        return sections
    }
}

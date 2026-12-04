import Foundation
import XCTest
@testable import EliteAutomation

final class EATriggerCatalogTests: XCTestCase {
    private func registry(_ ids: [String]) -> EARegistry {
        let registry = EARegistry()
        for id in ids { registry.register(.init(id: id, title: id, category: "Test", kind: .trigger)) }
        return registry
    }

    func testOnlyRegisteredTriggersAppearAndCustomComponentsRemainDiscoverable() {
        let registry = self.registry(["message.received", "custom.deviceEvent"])
        registry.register(.init(id: "notAnEvent", title: "Not an Event", category: "Test", kind: .action))
        let entries = EATriggerCatalog.entries(registry: registry)
        XCTAssertEqual(Set(entries.map(\.id)), Set(registry.components(kind: .trigger).map(\.id)).subtracting(["button.pressed"]))
        XCTAssertEqual(entries.filter { $0.categoryId == "buttons" }.map(\.id), ["button.anyPressed"])
        XCTAssertNotNil(registry.descriptor(id: "button.pressed"))
        XCTAssertFalse(entries.contains { $0.id == "account.profileChanged" || $0.id == "message.edited" })
        XCTAssertEqual(entries.first { $0.id == "custom.deviceEvent" }?.title, "custom.deviceEvent")
    }

    func testRussianTitlesCategoriesAndEnglishFallbackKeepStableIds() {
        let registry = self.registry(["message.received", "account.photoChanged"])
        let ru = EATriggerCatalog.entries(registry: registry, languageCode: "ru-RU")
        let english = EATriggerCatalog.entries(registry: registry, languageCode: "en")
        let fallback = EATriggerCatalog.entries(registry: registry, languageCode: "de")
        XCTAssertEqual(ru.first { $0.id == "account.photoChanged" }?.title, "Меняется моё фото профиля")
        XCTAssertEqual(ru.first { $0.id == "account.photoChanged" }?.category, "Мой профиль")
        XCTAssertEqual(ru.first { $0.id == "message.received" }?.categoryId, "messages")
        XCTAssertEqual(english.first { $0.id == "message.received" }?.title, "A message arrives")
        XCTAssertEqual(Set(ru.map(\.id)), Set(english.map(\.id)))
        XCTAssertEqual(fallback.first { $0.id == "message.received" }?.title, english.first { $0.id == "message.received" }?.title)
    }

    func testSearchMatchesMultipleWordsSynonymsAndEitherLanguage() {
        let registry = self.registry(["account.photoChanged", "message.photo", "message.audio", "chat.opened"])
        XCTAssertEqual(EATriggerCatalog.entries(registry: registry, languageCode: "ru", query: "  МОЙ   АВАТАР  ").map(\.id), ["account.photoChanged"])
        XCTAssertEqual(EATriggerCatalog.entries(registry: registry, languageCode: "ru", query: "music").map(\.id), ["message.audio"])
        XCTAssertEqual(EATriggerCatalog.entries(registry: registry, languageCode: "en", query: "музыка").map(\.id), ["message.audio"])
        XCTAssertTrue(EATriggerCatalog.entries(registry: registry, languageCode: "ru", query: "музыка", categoryId: "chats").isEmpty)
        XCTAssertTrue(EATriggerCatalog.entries(registry: registry, query: "music impossiblephrase").isEmpty)
    }

    func testCategoriesHaveStableOrderNoDuplicatesAndOnlyAvailableGroups() {
        let registry = self.registry(["message.photo", "message.received", "account.photoChanged", "call.incoming"])
        let categories = EATriggerCatalog.categories(registry: registry, languageCode: "ru")
        XCTAssertEqual(categories.map(\.id), ["messages", "profiles", "calls", "app", "buttons", "variables", "time"])
        XCTAssertEqual(Set(categories.map(\.id)).count, categories.count)
        XCTAssertFalse(categories.contains { $0.id == "chats" })
        XCTAssertTrue(categories.allSatisfy { !$0.title.isEmpty && !$0.icon.isEmpty })
    }

    func testAvailabilityAndParametersComeFromTheImplementation() {
        let descriptor = EAComponentDescriptor(id: "schedule.due", title: "Schedule", category: "Time", kind: .trigger,
            parameters: [.init(id: "fixture", title: "Fixture", types: [.number])], availability: [.foreground])
        let entry = EATriggerCatalog.entry(for: descriptor, languageCode: "ru")
        XCTAssertEqual(entry.descriptor, descriptor)
        XCTAssertTrue(entry.summary.contains("пока Elite открыт"))
        XCTAssertTrue(entry.summary.contains("просроченные"))
    }

    func testChoosingTheFirstEventCreatesOnlyARestorableDraft() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try EAStore(directory: directory, accountId: "first")
        let registry = self.registry(["message.received"])
        let event = try XCTUnwrap(EATriggerCatalog.entries(registry: registry, languageCode: "ru").first { $0.id == "message.received" })
        let draft = try EAAutomationLibrary.createDraft(for: event, folder: "Личные", in: store)
        let restored = try EAStore(directory: directory, accountId: "first").snapshot()

        XCTAssertEqual(draft.trigger, event.id)
        XCTAssertEqual(draft.name, event.title)
        XCTAssertEqual(draft.icon, event.icon)
        XCTAssertEqual(draft.color, String(format: "#%06X", event.color))
        XCTAssertEqual(draft.folder, "Личные")
        XCTAssertTrue(draft.blocks.isEmpty)
        XCTAssertTrue(draft.permissions.isEmpty)
        XCTAssertEqual(restored.drafts[draft.id], draft)
        XCTAssertEqual(EAAutomationLibrary.standaloneAutomations(in: restored), [draft])
        XCTAssertTrue(restored.automations.isEmpty)
        XCTAssertTrue(try EAStore(directory: directory, accountId: "other").snapshot().drafts.isEmpty)
    }

    func testEventLimitationsAreVisibleInsteadOfAdvertisingUnsupportedEvents() {
        let registry = self.registry(["message.read", "message.deleted", "reaction.received", "chat.unreadChanged"])
        let entries = EATriggerCatalog.entries(registry: registry, languageCode: "en")
        XCTAssertTrue(entries.first { $0.id == "message.read" }!.summary.contains("incoming"))
        XCTAssertTrue(entries.first { $0.id == "message.deleted" }!.summary.contains("known chat"))
        XCTAssertTrue(entries.first { $0.id == "reaction.received" }!.summary.contains("not every reaction"))
        XCTAssertTrue(entries.first { $0.id == "chat.unreadChanged" }!.summary.contains("currently open"))
    }

    func testButtonGesturesAreSeparatedWithoutHidingIndependentOrOrphanedWorkflows() {
        var state = EAState()
        state.automations = [
            .init(id: "tap", name: "Tap", trigger: "button.pressed"),
            .init(id: "long", name: "Long", trigger: "button.pressed"),
            .init(id: "double", name: "Double", trigger: "button.pressed"),
            .init(id: "incoming", name: "Auto Reply", trigger: "message.received"),
            .init(id: "manual", name: "Manual", trigger: "manual"),
            .init(id: "orphan", name: "Recoverable Button", trigger: "button.pressed")
        ]
        state.buttons = [
            .init(title: "Button", automationId: "tap", longPressAutomationId: "long", doublePressAutomationId: "double"),
            .init(title: "Existing workflow", automationId: "incoming", longPressAutomationId: "manual"),
            .init(title: "Not configured")
        ]
        XCTAssertEqual(EAAutomationLibrary.buttonAutomationIds(in: state), Set(["tap", "long", "double", "incoming", "manual"]))
        XCTAssertEqual(EAAutomationLibrary.standaloneAutomations(in: state).map(\.id), ["incoming", "manual", "orphan"])
        state.buttons.removeAll()
        XCTAssertEqual(EAAutomationLibrary.standaloneAutomations(in: state), state.automations)
    }

    func testLibraryShowsUnpublishedEditsOnceAndKeepsButtonGestureDraftsInTheirEditor() {
        var state = EAState()
        let saved = EAAutomation(name: "Saved")
        let fresh = EAAutomation(name: "My Draft")
        let gesture = EAAutomation(name: "Long Press", trigger: "button.pressed")
        state.automations = [saved]
        state.drafts = [saved.id: saved, fresh.id: fresh, gesture.id: gesture]
        XCTAssertEqual(EAAutomationLibrary.standaloneAutomations(in: state).map(\.id), [saved.id, fresh.id])
    }

    func testSnapshotInitialLoadingAndDuplicateViewsDoNotGenerateEvents() {
        var observer = EAValueSnapshotObserver()
        let initial: [String: EAValue] = ["firstName": .text("Alex"), "photo": .list([])]
        XCTAssertNil(observer.update(initial, isForeground: true))
        XCTAssertNil(observer.update(initial, isForeground: true))
        let changed: [String: EAValue] = ["firstName": .text("Alexander"), "photo": .list([.text("photo-1")])]
        let result = observer.update(changed, isForeground: true)
        XCTAssertEqual(result?.changedKeys, ["firstName", "photo"])
        XCTAssertEqual(result?.previous, initial)
        XCTAssertEqual(result?.current, changed)
        XCTAssertNil(observer.update(changed, isForeground: true))
    }

    func testBackgroundChangesRefreshTheBaselineWithoutReplayOnForeground() {
        var observer = EAValueSnapshotObserver()
        XCTAssertNil(observer.update(["username": .text("one")], isForeground: true))
        XCTAssertNil(observer.update(["username": .text("two")], isForeground: false))
        XCTAssertNil(observer.update(["username": .text("two")], isForeground: true))
        XCTAssertEqual(observer.update(["username": .text("three")], isForeground: true)?.previous["username"], .text("two"))
    }

    func testMissingProfileResetsBaselineAndFieldsCanBeRemoved() {
        var observer = EAValueSnapshotObserver()
        XCTAssertNil(observer.update(["username": .text("one")], isForeground: true))
        XCTAssertNil(observer.update(nil, isForeground: true))
        XCTAssertNil(observer.update(["username": .text("two"), "photo": .text("photo")], isForeground: true))
        let result = observer.update(["username": .text("two")], isForeground: true)
        XCTAssertEqual(result?.changedKeys, ["photo"])
    }
}

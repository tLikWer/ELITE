import XCTest
@testable import EliteAutomation

final class EAScheduleDraftTests: XCTestCase {
    func testDraftSurvivesRelaunchAndDiscardLeavesTheLiveScheduleAlone() throws {
        let document = EAAutomation(name: "Weekly", trigger: "schedule.due")
        let live = EASchedule(automationId: document.id, nextDate: Date(timeIntervalSince1970: 10), interval: 900)
        var draft = EAScheduleDraft(schedules: [live])
        draft.edited[0].interval = 3600
        var state = EAState()
        state.automations = [document]
        state.schedules = [live]
        state.storeDraft(document, schedule: draft)
        let reopened = try JSONDecoder().decode(EAState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(reopened.schedules, [live])
        XCTAssertEqual(reopened.draftSchedules?[document.id]?.edited.first?.interval, 3600)
        XCTAssertEqual(reopened.drafts[document.id], document)
        state.discardDraft(document.id)
        XCTAssertNil(state.draftSchedules?[document.id])
        XCTAssertEqual(state.schedules, [live])
        var renamed = document
        renamed.name = "Temporary"
        state.storeDraft(renamed, schedule: nil)
        state.storeDraft(document, schedule: nil)
        XCTAssertNil(state.drafts[document.id])
    }

    func testPublishingPreservesTimeAlreadyAdvancedByScheduler() {
        let automation = EAAutomation(name: "Scheduled", trigger: "schedule.due", maximumEventAge: 120)
        let first = EASchedule(automationId: automation.id, nextDate: Date(timeIntervalSince1970: 10), interval: 60)
        let second = EASchedule(automationId: automation.id, nextDate: Date())
        let other = EASchedule(automationId: "other", nextDate: Date())
        var state = EAState()
        state.schedules = [first, second, other]
        var draft = EAScheduleDraft(schedules: [first, second])
        draft.edited[0].interval = 900
        draft.edited.removeLast()
        let inserted = EASchedule(automationId: automation.id, nextDate: Date())
        draft.edited.append(inserted)
        state.storeDraft(automation, schedule: draft)
        state.schedules[0].nextDate = Date(timeIntervalSince1970: 130)
        state.publish(automation)
        XCTAssertEqual(state.schedules.first { $0.id == first.id }?.nextDate, Date(timeIntervalSince1970: 130))
        XCTAssertEqual(state.schedules.first { $0.id == first.id }?.interval, 900)
        XCTAssertEqual(state.schedules.first { $0.id == inserted.id }?.maximumLateness, 120)
        XCTAssertFalse(state.schedules.contains { $0.id == second.id })
        XCTAssertTrue(state.schedules.contains(other))
        XCTAssertNil(state.draftSchedules?[automation.id])
        XCTAssertNil(state.drafts[automation.id])
    }

    func testImportAndExportIncludeReviewedScheduleAndRemapOwner() throws {
        let registry = EARegistry()
        let source = EAStore.inMemory(accountId: "source")
        let document = EAAutomation(name: "Sunday", trigger: "schedule.due", enabled: true)
        let original = EASchedule(automationId: document.id, nextDate: Date(timeIntervalSince1970: 6400), interval: 604800)
        var draft = EAScheduleDraft(schedules: [original])
        draft.edited[0].interval = 86400
        try source.update { $0.automations = [document]; $0.schedules = [original]; $0.storeDraft(document, schedule: draft) }
        let target = EAStore.inMemory(accountId: "target")
        let saved = try target.reviewImport(data: source.export(automationIds: [document.id]), registry: registry)
        XCTAssertEqual(saved.schedules.first?.interval, 604800)
        let edited = try target.reviewImport(data: source.export(automationIds: [document.id], editing: document), registry: registry)
        XCTAssertEqual(edited.schedules.first?.interval, 86400)
        try target.importReviewed(edited, permissions: [])
        let imported = target.snapshot()
        XCTAssertEqual(imported.automations.first?.enabled, false)
        XCTAssertEqual(imported.schedules.first?.automationId, imported.automations.first?.id)
        XCTAssertNotEqual(imported.schedules.first?.id, original.id)
        XCTAssertEqual(source.snapshot().schedules, [original])
        let legacy = #"{"version":1,"automations":[],"buttons":[]}"#.data(using: .utf8)!
        XCTAssertTrue(try source.reviewImport(data: legacy, registry: registry).schedules.isEmpty)
    }
}

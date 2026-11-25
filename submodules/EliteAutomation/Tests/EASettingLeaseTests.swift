import XCTest
@testable import EliteAutomation

final class EASettingLeaseTests: XCTestCase {
    func testLeavingChatRestoresPriorAnonymousState() {
        let manager = EASettingLeaseManager<Bool>()
        XCTAssertEqual(manager.acquire(owner: "privateChats", scope: "chatA", priority: 0, value: true, current: false), true)
        XCTAssertEqual(manager.releaseScope("chatA", current: true), false)
        XCTAssertTrue(manager.activeLeases.isEmpty)
        XCTAssertNil(manager.releaseScope("chatA", current: false))
    }

    func testSameValueLeaseKeepsItsBaseline() {
        let manager = EASettingLeaseManager<Bool>()
        XCTAssertNil(manager.acquire(owner: "privateChats", scope: "chatA", priority: 0, value: true, current: true))
        XCTAssertNil(manager.releaseScope("chatA", current: true))
        XCTAssertTrue(manager.activeLeases.isEmpty)
    }

    func testHigherPriorityWinsThenRevealsLowerPriority() {
        let manager = EASettingLeaseManager<String>()
        XCTAssertEqual(manager.acquire(owner: "low", scope: "A", priority: 1, value: "blue", current: "original"), "blue")
        XCTAssertEqual(manager.acquire(owner: "high", scope: "A", priority: 10, value: "red", current: "blue"), "red")
        XCTAssertNil(manager.acquire(owner: "lowest", scope: "A", priority: 0, value: "green", current: "red"))
        XCTAssertEqual(manager.activeLeases.map(\.owner), ["high", "low", "lowest"])
        XCTAssertEqual(manager.release(owner: "high", scope: "A", current: "red"), "blue")
        XCTAssertEqual(manager.release(owner: "low", scope: "A", current: "blue"), "green")
        XCTAssertEqual(manager.release(owner: "lowest", scope: "A", current: "green"), "original")
    }

    func testReacquiringOwnerDoesNotReplaceOriginalBaseline() {
        let manager = EASettingLeaseManager<String>()
        XCTAssertEqual(manager.acquire(owner: "owner", scope: "A", priority: 3, value: "first", current: "original"), "first")
        XCTAssertEqual(manager.acquire(owner: "owner", scope: "A", priority: 3, value: "second", current: "first"), "second")
        XCTAssertEqual(manager.activeLeases.count, 1)
        XCTAssertEqual(manager.releaseScope("A", current: "second"), "original")
    }

    func testEqualPriorityUsesMostRecentOwner() {
        let manager = EASettingLeaseManager<String>()
        _ = manager.acquire(owner: "first", scope: "A", priority: 2, value: "first", current: "base")
        XCTAssertEqual(manager.acquire(owner: "second", scope: "A", priority: 2, value: "second", current: "first"), "second")
        XCTAssertEqual(manager.release(owner: "second", scope: "A", current: "second"), "first")
        XCTAssertEqual(manager.releaseAll(current: "first"), "base")
    }

    func testManualChangeIsNotOverwrittenOnClose() {
        let manager = EASettingLeaseManager<String>()
        _ = manager.acquire(owner: "automatic", scope: "A", priority: 100, value: "automatic", current: "base")
        XCTAssertNil(manager.releaseScope("A", current: "manual"))
        XCTAssertTrue(manager.activeLeases.isEmpty)
        XCTAssertNil(manager.releaseAll(current: "manual"))
    }

    func testSameValuedExplicitManualChangeCancelsRestoration() {
        let manager = EASettingLeaseManager<Bool>()
        _ = manager.acquire(owner: "automatic", scope: "A", priority: 100, value: true, current: false)
        manager.externalChange(true)
        XCTAssertNil(manager.releaseScope("A", current: true))
        XCTAssertTrue(manager.activeLeases.isEmpty)
    }

    func testSwitchingChatsDoesNotRestoreOtherChatLease() {
        let manager = EASettingLeaseManager<String>()
        _ = manager.acquire(owner: "A", scope: "chatA", priority: 0, value: "red", current: "base")
        XCTAssertEqual(manager.acquire(owner: "B", scope: "chatB", priority: 1, value: "blue", current: "red"), "blue")
        XCTAssertNil(manager.releaseScope("chatA", current: "blue"))
        XCTAssertEqual(manager.releaseScope("chatB", current: "blue"), "base")
    }

    func testCloseThenOpenTakesFreshBaseline() {
        let manager = EASettingLeaseManager<Bool>()
        _ = manager.acquire(owner: "automation", scope: "A", priority: 0, value: true, current: false)
        XCTAssertEqual(manager.releaseScope("A", current: true), false)
        XCTAssertEqual(manager.acquire(owner: "automation", scope: "B", priority: 0, value: true, current: false), true)
        XCTAssertEqual(manager.releaseAll(current: true), false)
    }

    func testIndependentAccountsDoNotShareClaims() {
        let first = EASettingLeaseManager<Bool>()
        let second = EASettingLeaseManager<Bool>()
        _ = first.acquire(owner: "owner", scope: "chat", priority: 10, value: true, current: false)
        XCTAssertNil(second.releaseScope("chat", current: false))
        XCTAssertTrue(second.activeLeases.isEmpty)
        XCTAssertEqual(first.effectiveValue, true)
    }
}

import Foundation
import EliteAutomation
import SwiftSignalKit

private struct EliteChatHeaderAvatarState: Equatable {
    var gradient: EliteAvatarGradientAnimation?
}

/// Main-queue owner of temporary requests. Persistent appearance is never written or restored.
final class EliteAutomationAvatarScopes {
    private let settings: EliteReadReceiptSettings
    private var leases: [Int64: EASettingLeaseManager<EliteChatHeaderAvatarState>] = [:]
    private var runs: [Int64: [String: String]] = [:]

    init(settings: EliteReadReceiptSettings) { self.settings = settings }

    func acquire(peerId: Int64, owner: String, runId: String, priority: Int, gradient: EliteAvatarGradientAnimation) {
        assert(Queue.mainQueue().isCurrent())
        let manager = self.leases[peerId] ?? EASettingLeaseManager<EliteChatHeaderAvatarState>()
        self.leases[peerId] = manager
        self.runs[peerId, default: [:]][owner] = runId
        if let decision = manager.acquire(owner: owner, scope: String(peerId), priority: priority, value: .init(gradient: gradient), current: .init(gradient: self.settings.chatHeaderGradient(peerId: peerId))) {
            self.settings.setChatHeaderGradient(peerId: peerId, value: decision.gradient)
        }
    }

    func release(peerId: Int64) {
        assert(Queue.mainQueue().isCurrent())
        if let decision = self.leases.removeValue(forKey: peerId)?.releaseAll(current: .init(gradient: self.settings.chatHeaderGradient(peerId: peerId))) {
            self.settings.setChatHeaderGradient(peerId: peerId, value: decision.gradient)
        }
        self.runs.removeValue(forKey: peerId)
    }

    func releaseAll() {
        for peerId in Array(self.leases.keys) { self.release(peerId: peerId) }
    }

    func finish(runId: String, succeeded: Bool) {
        assert(Queue.mainQueue().isCurrent())
        guard !succeeded else { return }
        let matches = self.runs.flatMap { peerId, owners in owners.compactMap { owner, value in value == runId ? (peerId, owner) : nil } }
        for (peerId, owner) in matches {
            if let decision = self.leases[peerId]?.release(owner: owner, scope: String(peerId), current: .init(gradient: self.settings.chatHeaderGradient(peerId: peerId))) {
                self.settings.setChatHeaderGradient(peerId: peerId, value: decision.gradient)
            }
            self.runs[peerId]?.removeValue(forKey: owner)
            if self.runs[peerId]?.isEmpty == true { self.runs.removeValue(forKey: peerId); self.leases.removeValue(forKey: peerId) }
        }
    }
}

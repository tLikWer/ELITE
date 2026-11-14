import Foundation
import SwiftSignalKit

extension EliteReadReceiptSettings {
    public var chatQuickActionsSignal: Signal<[EliteChatQuickAction], NoError> {
        return Signal { subscriber in
            let emit = { subscriber.putNext(self.chatQuickActions) }
            let observer = Self.observeChanges(emit)
            emit()
            return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
        } |> distinctUntilChanged
    }

    public var deviceIdentitySignal: Signal<EliteDeviceIdentity, NoError> {
        return Signal { subscriber in
            let emit = { subscriber.putNext(self.deviceIdentity) }
            let observer = Self.observeChanges(emit)
            emit()
            return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
        } |> distinctUntilChanged
    }

    public var readReceiptsSuppressedSignal: Signal<Bool, NoError> {
        return Signal { subscriber in
            let emit = { subscriber.putNext(self.isEnabled) }
            let observer = Self.observeChanges(emit)
            emit()
            return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
        } |> distinctUntilChanged
    }

    public var filterSignal: Signal<String, NoError> {
        return Signal { subscriber in
            let emit = { subscriber.putNext(self.filterEnabled ? self.filterWords : "") }
            let observer = Self.observeChanges(emit)
            emit()
            return ActionDisposable { NotificationCenter.default.removeObserver(observer) }
        } |> distinctUntilChanged
    }
    public var activityModeSignal: Signal<EliteActivityMode, NoError> {
        return Signal { subscriber in
            let observer = Self.observeChanges {
                subscriber.putNext(self.activityMode)
            }
            subscriber.putNext(self.activityMode)
            return ActionDisposable {
                NotificationCenter.default.removeObserver(observer)
            }
        }
        |> distinctUntilChanged
    }
}

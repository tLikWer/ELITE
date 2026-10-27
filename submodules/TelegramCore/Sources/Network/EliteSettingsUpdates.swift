import Foundation
import SwiftSignalKit

extension EliteReadReceiptSettings {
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

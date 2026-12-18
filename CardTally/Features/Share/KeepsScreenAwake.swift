import SwiftUI
import UIKit

extension View {
    /// Keeps the screen from locking while `isOn`, so iOS doesn't suspend the app and disconnect the other phones.
    func keepsScreenAwake(_ isOn: Bool) -> some View {
        onAppear { UIApplication.shared.isIdleTimerDisabled = isOn }
            .onChange(of: isOn) { UIApplication.shared.isIdleTimerDisabled = isOn }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

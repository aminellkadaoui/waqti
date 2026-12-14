import SwiftUI

/// SwiftUI crashes the whole app when a view reads a store that is missing from its environment, and macOS
/// can lose inherited stores in floating windows, popups and views that are animating out. So every
/// floating window, popup, sheet and popover gets all of the app's stores attached directly.
/// WaqtApp sets `wrap` at launch, before any view exists.
enum PanelEnvironment {
    nonisolated(unsafe) static var wrap: (AnyView) -> AnyView = { $0 }
}

extension View {
    /// Attach every app store directly to this view (used for popups, sheets and popovers).
    func allStores() -> some View { PanelEnvironment.wrap(AnyView(self)) }
}

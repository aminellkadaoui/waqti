import SwiftUI

/// Floating windows made with NSHostingView live outside the SwiftUI scenes, so they don't get the
/// stores the scenes inject. The menu bar sets this at launch to add all of them to such a window.
enum PanelEnvironment {
    nonisolated(unsafe) static var wrap: (AnyView) -> AnyView = { $0 }
}

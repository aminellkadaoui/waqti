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

/// The app's one copy of each store, registered at launch (WaqtApp). `@Store` falls back to these.
enum StoreRegistry {
    nonisolated(unsafe) private static var stores: [ObjectIdentifier: AnyObject] = [:]
    static func register<T: AnyObject>(_ store: T) { stores[ObjectIdentifier(T.self)] = store }
    static func get<T: AnyObject>(_ type: T.Type) -> T? { stores[ObjectIdentifier(type)] as? T }
}

/// Use instead of `@Environment(SomeStore.self)`: SwiftUI's version crashes the whole app when the store is
/// missing from a view's environment (macOS sometimes loses it in popups, menus and windows). This one reads
/// the environment when it is there and otherwise uses the app's registered copy, so it can never crash.
/// Views still update when the store changes (Observation tracks the properties read, wherever the object came from).
@propertyWrapper
struct Store<T: AnyObject & Observable>: DynamicProperty {
    @Environment(T.self) private var fromEnvironment: T?
    init() {}
    var wrappedValue: T {
        if let s = fromEnvironment { return s }
        if let s = StoreRegistry.get(T.self) { return s }
        fatalError("Store \(T.self) was never registered")
    }
}

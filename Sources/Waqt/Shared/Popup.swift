import SwiftUI

/// Modal windows that open with a scale animation (instead of macOS sheets sliding down).
/// Content closes itself through `close()` (see `PopupCloser`).
private struct ClosePopupKey: EnvironmentKey { static let defaultValue: (() -> Void)? = nil }
extension EnvironmentValues {
    var closePopup: (() -> Void)? {
        get { self[ClosePopupKey.self] }
        set { self[ClosePopupKey.self] = newValue }
    }
}

private struct PopupFrame<Content: View>: View {
    let close: () -> Void
    /// False: a click outside or Esc does not close it (a required update); the content closes itself.
    var dismissable = true
    let content: Content
    @State private var shown = false
    var body: some View {
        ZStack {
            Color.black.opacity(shown ? 0.35 : 0).ignoresSafeArea().onTapGesture { if dismissable { close() } }
            content
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.08)))
                .shadow(color: .black.opacity(0.35), radius: 30, y: 12)
                .scaleEffect(shown ? 1 : 0.9)
                .opacity(shown ? 1 : 0)
                .environment(\.closePopup, close)
                .environment(\.layoutDirection, AppLanguage.direction)
                .allStores()
        }
        .onAppear { withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { shown = true } }
        .onExitCommand { if dismissable { close() } }
    }
}

extension View {
    func popup<Item: Identifiable, C: View>(item: Binding<Item?>, @ViewBuilder content: @escaping (Item) -> C) -> some View {
        overlay {
            if let it = item.wrappedValue {
                PopupFrame(close: { withAnimation(.easeOut(duration: 0.15)) { item.wrappedValue = nil } }, content: content(it))
                    .transition(.opacity)
            }
        }
    }

    func popup<C: View>(isPresented: Binding<Bool>, dismissable: Bool = true, @ViewBuilder content: @escaping () -> C) -> some View {
        overlay {
            if isPresented.wrappedValue {
                PopupFrame(close: { withAnimation(.easeOut(duration: 0.15)) { isPresented.wrappedValue = false } }, dismissable: dismissable, content: content())
                    .transition(.opacity)
            }
        }
    }
}

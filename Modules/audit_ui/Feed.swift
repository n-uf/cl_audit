// audit_ui: cl_audit's screens. Views here draw values and call closures; the app owns what they show and what they do
// (Modules/README.md; the shared UI design, §1b and §1d). This module imports only what's below it, never the app.
import SwiftUI

/// A screen's live value. The app owns the feed and sets `value` on its existing triggers (the tick timer, notifications,
/// file watches); a screen observes it. Setting a value equal to the current one publishes nothing, so a refresh that
/// finds no change redraws nothing. The read that fills it (a file, a status) happens in the app's refresh, never in a
/// view's `body`.
public final class Feed<Value: Equatable>: ObservableObject {
    private var stored: Value

    public init(_ value: Value) { stored = value }

    public var value: Value {
        get { stored }
        set {
            guard newValue != stored else { return }
            objectWillChange.send()
            stored = newValue
        }
    }
}

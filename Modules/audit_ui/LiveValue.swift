// audit_ui · a value that is worked out when a view asks for it, from objects of the app's that change: `Feed` (ProfileCore's) is a value
// the app sets, this one is a value the app computes. The view gets plain values and never sees the objects; when one of them says
// it will change, the view draws again and reads the value again, as if it observed the object itself.
import SwiftUI

public final class LiveValue<Value>: ObservableObject {
    private let read: () -> Value
    /// Each source's subscription, for as long as this lives.
    private var watching: [AnyObject] = []

    /// `sources`: the objects the value is worked out from. `read`: the value now.
    public init(_ sources: [any ObservableObject] = [], _ read: @escaping () -> Value) {
        self.read = read
        for s in sources { watch(s) }
    }

    private func watch<Source: ObservableObject>(_ source: Source) {
        watching.append(source.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() })
    }

    /// The value now.
    public var value: Value { read() }
}

/// An object of the app's that lives as long as a view does: what a card has counted, listed or is busy with. The view keeps it (made
/// once, `@StateObject`) and draws again when it changes; only the app knows what it is, and reads it to say what the view shows.
public final class LiveOwner: ObservableObject {
    public let object: any ObservableObject
    private var watching: AnyObject?

    public init(_ object: any ObservableObject) {
        self.object = object
        watch(object)
    }

    private func watch<Source: ObservableObject>(_ source: Source) {
        watching = source.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }
}

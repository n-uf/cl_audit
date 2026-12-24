// audit_ui · things that are slow to make and asked for at every redraw (formatters), each made once for its key and kept. From any thread:
// views ask for words, and so does the app where it works a card's value out.
import Foundation

final class MadeOnce<Value>: @unchecked Sendable {        // (what is kept is only ever touched under the lock)
    private let lock = NSLock()
    private var made: [String: Value] = [:]

    /// The one kept under `key`, made now when there is none yet. It is never changed after.
    func kept(_ key: String, _ make: () -> Value) -> Value {
        lock.lock(); defer { lock.unlock() }
        if let v = made[key] { return v }
        let v = make()
        made[key] = v
        return v
    }
}

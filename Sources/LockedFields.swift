// LockedFields: the changing fields of a class whose work hops between queues, behind one lock, so the class itself holds nothing but
// constants and may be handed from one queue to another (a plain Sendable class).
//
// Each read and each set of a field is whole. A change made from a field's own value (`count += 1`) is a read and then a set: a class that does
// that keeps to one queue for it, as it did before (its comment says which).

import os

extension OSAllocatedUnfairLock {
    /// Puts `value` in place of what the lock holds, which is let go of once the lock is free: letting go of it (a closure's captures, say) may
    /// run code of its own.
    func replace(with value: State) {
        let old = withLockUnchecked { held -> State in
            let was = held; held = value; return was
        }
        withExtendedLifetime(old) {}
    }
}

/// `Fields`: a struct with the class's variables, each read and set by its name (`fields.count = 1`).
@dynamicMemberLookup
struct LockedFields<Fields>: Sendable {
    private let lock: OSAllocatedUnfairLock<Fields>

    init(_ fields: Fields) { lock = OSAllocatedUnfairLock(uncheckedState: fields) }

    subscript<Value>(dynamicMember field: WritableKeyPath<Fields, Value>) -> Value {
        get { lock.withLockUnchecked { $0[keyPath: field] } }
        nonmutating set {
            let old = lock.withLockUnchecked { fields -> Value in
                let was = fields[keyPath: field]; fields[keyPath: field] = newValue; return was
            }
            withExtendedLifetime(old) {}        // (let go of once the lock is free)
        }
    }
}

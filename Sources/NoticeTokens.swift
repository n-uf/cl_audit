// NoticeTokens: the notices an object on the main actor hears, let go of when that object ends. An object of its own, so nothing of the main
// actor's is touched at that end, whichever thread it comes on (a notification center takes an observer back from any).

import Foundation

final class NoticeTokens {
    private var held: [(center: NotificationCenter, token: NSObjectProtocol)] = []

    /// Hears `name` on the main queue, from `center`, for as long as this lives. `heard` runs on the main thread.
    @MainActor func hear(_ name: Notification.Name, from center: NotificationCenter, object: Any? = nil, _ heard: @escaping @MainActor @Sendable () -> Void) {
        held.append((center, center.addObserver(forName: name, object: object, queue: .main) { _ in MainActor.assumeIsolated { heard() } }))
    }

    deinit { for h in held { h.center.removeObserver(h.token) } }
}

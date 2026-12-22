// The time the views show: now, except in an offscreen render, which pins it so that its pictures and the widths of its
// words are the same on any day. Only what a render of the full limit's rows draws reads it so far (the rows and their box,
// the time-gone mark, the card's tile and plan badge, the panel's "Updated …").

import Foundation

enum ViewClock {
    /// Offscreen renders only: the time the views show in place of the real one.
    nonisolated(unsafe) static var pinned: Date?

    /// `live`: the time to show while nothing is pinned (a timeline's date).
    static func now(_ live: Date = Date()) -> Date { pinned ?? live }
}

// audit_ui · the time the views show: now, except in an offscreen render, which pins it so that its pictures and the widths of its
// words are the same on any day. Only what a render of the full limit's rows draws reads it so far (the rows and their box,
// the time-gone mark, the card's tile and plan badge, the panel's "Updated …").

import Foundation

public enum ViewClock {
    /// A render's seam: the time the views show in place of the real one (only a test build has it as a variable).
    #if CL_AUDIT_TESTING
    nonisolated(unsafe) public static var pinned: Date?
    #else
    public static let pinned: Date? = nil
    #endif

    /// `live`: the time to show while nothing is pinned (a timeline's date).
    public static func now(_ live: Date = Date()) -> Date { pinned ?? live }
}

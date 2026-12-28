// ISODateReader: ISO 8601 dates read with one formatter kept for good (making one costs far more than reading a date, and a history scan reads
// thousands), from any thread: the formatter isn't said to be safe to share, so one date is read at a time.

import Foundation
import os

struct ISODateReader: Sendable {
    private let formatter: OSAllocatedUnfairLock<ISO8601DateFormatter>

    init(_ options: ISO8601DateFormatter.Options) {
        let f = ISO8601DateFormatter()
        f.formatOptions = options
        formatter = OSAllocatedUnfairLock(uncheckedState: f)
    }

    /// The date `text` says, or nil when it isn't one in just this form.
    func date(from text: String) -> Date? { formatter.withLock { $0.date(from: text) } }
}

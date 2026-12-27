// Reply: one assistant reply as the usage history keeps it: when, by whom, with which model, and its token counts (never its text).
// Read from the session files by StatsScanner.swift; priced, counted and joined by Pricing, StatsFacts and LimitHistory. A leaf: values only.

import Foundation

struct Reply {
    let account: String        // account id
    let date: Date
    let model: String          // "Opus 5.5"
    let project: String
    let surface: String
    let tokens: Int            // input + cache writes + output (cache reads are left out: they dwarf the rest)
    // each kind on its own, for the CSV export and the cost estimate
    var modelID = ""           // "claude-opus-5-5"
    var input = 0
    var output = 0
    var cacheWrite5m = 0
    var cacheWrite1h = 0
    var cacheRead = 0
    var fast = false           // usage.speed "fast"
    var usOnly = false         // usage.inference_geo "us"
    var session = ""           // the line's sessionId (an id only, never text): StatsFacts and the limit history count sessions by it
}

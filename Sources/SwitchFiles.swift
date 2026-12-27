// SwitchFiles: what a switch, a transfer and a restore do with one session entry's bytes: the hash they go by, the entry as another account's
// folder may have it, the file placed there, and which folder that is. Pure leaf: SwitchLedger has the same names for its callers.
//
// Adapted from claude-transplant, Copyright (c) 2026 Vitaliy Hayda, under the MIT License:
//   Permission is hereby granted, free of charge, to any person obtaining a copy of this software and associated
//   documentation files (the "Software"), to deal in the Software without restriction, including without limitation the
//   rights to use, copy, modify, merge, publish, distribute, sublicense, and/or sell copies of the Software, and to
//   permit persons to whom the Software is furnished to do so, subject to the following conditions: The above copyright
//   notice and this permission notice shall be included in all copies or substantial portions of the Software.
//   THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE
//   WARRANTIES OF MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
//   COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR
//   OTHERWISE, ARISING FROM, OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.

import CryptoKit
import Foundation
import ProfileCore

enum SwitchError: Error, Equatable, CustomStringConvertible {
    case notReady(String), busy(String), windowOpen, failed(String)
    /// The backup before the move couldn't be made (or the window opened while it was): nothing moved.
    case backup(String)
    var description: String {
        switch self {
        case .notReady(let s), .busy(let s), .failed(let s), .backup(let s): return s
        case .windowOpen: return "The profile's Claude window opened during the switch; stopped. Undo puts back what moved."
        }
    }
}

enum SwitchFiles {
    /// The window's folder of sessions for one account and organisation.
    static func scopeDir(_ dataDir: String, _ s: SeatID) -> String {
        ((dataDir as NSString).expandingTildeInPath as NSString).appendingPathComponent("claude-code-sessions/\(s.account)/\(s.organization)")
    }

    // MARK: a session entry in another account's folder

    /// The old account's error keys go; its Remote Control ids are cleared. An entry with neither is kept byte for byte.
    static let accountErrorKeys = ["error", "errorAt", "priorErrorMark"]

    static func placed(_ original: Data) throws -> Data {
        guard var j = try JSONSerialization.jsonObject(with: original) as? [String: Any] else { throw SwitchError.failed("not a session entry") }
        let errors = accountErrorKeys.filter { j[$0] != nil }
        let bridges = (j["bridgeSessionIds"] as? [Any]).map { !$0.isEmpty } ?? false
        guard !errors.isEmpty || bridges else { return original }
        for k in errors { j.removeValue(forKey: k) }
        if bridges { j["bridgeSessionIds"] = [String]() }
        return try JSONSerialization.data(withJSONObject: j, options: [.withoutEscapingSlashes])
    }

    /// A new file, never over an existing one: written to a private temp file beside it, then linked into place (CreateOnly).
    static func writeNew(_ path: String, _ data: Data) throws {
        let dir = (path as NSString).deletingLastPathComponent, leaf = (path as NSString).lastPathComponent
        let tmp = (dir as NSString).appendingPathComponent(".\(leaf).\(UUID().uuidString).tmp")
        switch CreateOnly.write(data, as: path, temp: tmp, sync: false) {
        case .created: return
        case .exists: throw SwitchError.failed("\(leaf) is already there")
        // (never the folder's path: it holds the account's and the organisation's ids, which nothing shown may name)
        case .notMade, .notWhole: throw SwitchError.failed("couldn't write in the account's sessions folder")
        case .failed: throw SwitchError.failed("couldn't place \(leaf)")
        }
    }

    static func sha(_ d: Data) -> String { SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined() }
}

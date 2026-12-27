// PlainWords: what went wrong, in words that name no path and no id. Pure: it reads nothing and knows no type of the app's.

import Foundation

/// Words for what went wrong, for every note, problem, failure line, notification and log that comes from a file operation:
/// a thrown error as fixed words (never the system's own text, which names the path, and under a window's
/// claude-code-sessions that path holds the account's and organisation's ids), and any text that may hold such a path with the
/// folder named by its role. Whatever the "Show emails" setting says: the ids are never shown.
enum PlainWords {
    /// The role every folder under a window's sessions is named by.
    static let sessionsFolder = "the account's sessions folder"

    /// A thrown error in words that name no path. The system's errors (Cocoa, POSIX) say what happened from their code; cl_audit's
    /// own (SwitchError, BackupError, …) keep their own words, with any path under a sessions folder named by its role.
    static func why(_ error: Error) -> String {
        let ns = error as NSError
        if ns.domain == NSCocoaErrorDomain || ns.domain == NSPOSIXErrorDomain {
            return reason(domain: ns.domain, code: ns.code, under: ns.userInfo[NSUnderlyingErrorKey] as? NSError)
        }
        // any other system error (an NSError of another domain, or one of Foundation's own, URLError say): its code only, never
        // its text, which can carry the path in its user info
        if type(of: error) is NSError.Type || String(reflecting: type(of: error)).hasPrefix("Foundation.") {
            return "the system couldn't do it (error \(ns.code))"
        }
        return noSessionPaths("\(error)")
    }

    /// The problems a receipt keeps, as one note: each said through `stored(_:)`, then joined.
    static func stored<S: Sequence>(_ problems: S) -> String where S.Element == String {
        problems.map { stored($0) }.joined(separator: " ")
    }

    /// One problem a receipt keeps, as it is shown. A receipt saved by an earlier build (26.11.86 and before) can hold a raw
    /// system error ("x.json didn't move: Error Domain=… UserInfo={NSFilePath=…/claude-code-sessions/<id>/<id>/…}") or a
    /// system sentence naming a folder by its id ("… in the folder “<id>”"): the raw error is said in fixed words, a path
    /// through a sessions folder by its role, a folder named by an id as "…". A problem this build wrote is said as it is.
    static func stored(_ line: String) -> String {
        var t = line
        if let r = t.range(of: "Error Domain=") {
            t = String(t[..<r.lowerBound]) + "the system couldn't do it" + (line.hasSuffix(".") ? "." : "")
        }
        t = noSessionPaths(t)
        let quotedID = #"[“"'‘][0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}[”"'’]"#
        guard let re = try? NSRegularExpression(pattern: quotedID) else { return t }
        return re.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "“…”")
    }

    /// `text` with every path that runs through a window's sessions folder (and what follows it: the ids) named by its role.
    static func noSessionPaths(_ text: String) -> String {
        guard text.contains("claude-code-sessions") || text.contains("local-agent-mode-sessions") else { return text }
        let pattern = #"[^\s"'“”‘’()<>]*(claude-code-sessions|local-agent-mode-sessions)[^\s"'“”‘’()<>]*"#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return sessionsFolder }
        let whole = NSRange(text.startIndex..., in: text)
        return re.stringByReplacingMatches(in: text, range: whole, withTemplate: NSRegularExpression.escapedTemplate(for: sessionsFolder))
    }

    /// A path a backup or an archive names (it holds the account's and organisation's ids as folder names): every id (a UUID, or
    /// its first 8 or more characters) as "…". For the words that quote what a file claims.
    static func noIds(_ text: String) -> String {
        guard let re = try? NSRegularExpression(pattern: "[0-9a-fA-F]{8}(?:-[0-9a-fA-F]{1,4}){0,3}(?:-[0-9a-fA-F]{1,12})?") else { return "…" }
        return re.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "…")
    }

    private static func reason(domain: String, code: Int, under: NSError?) -> String {
        let posix: Int32? = domain == NSPOSIXErrorDomain ? Int32(truncatingIfNeeded: code)
            : under.flatMap { $0.domain == NSPOSIXErrorDomain ? Int32(truncatingIfNeeded: $0.code) : nil }
        switch (domain == NSCocoaErrorDomain ? code : nil, posix) {
        case (257?, _), (513?, _), (_, EACCES?), (_, EPERM?): return "the system refused it (no permission)"
        case (4?, _), (260?, _), (_, ENOENT?): return "something it needed isn't there"
        case (516?, _), (_, EEXIST?), (_, ENOTEMPTY?): return "something is already there"
        case (640?, _), (_, ENOSPC?), (_, EDQUOT?): return "the disk is full"
        case (642?, _), (_, EROFS?): return "the volume is read-only"
        case (_, ENOTDIR?): return "a file is where a folder should be"
        case (_, EISDIR?): return "a folder is where a file should be"
        case (_, EBUSY?): return "it is in use"
        case (_, ELOOP?): return "a link is in the way"
        case (_, EXDEV?): return "it can't be moved to another volume"
        case (258?, _), (514?, _): return "a name it needed isn't valid"
        default: return "the system couldn't do it (error \(posix.map { Int($0) } ?? code))"
        }
    }
}

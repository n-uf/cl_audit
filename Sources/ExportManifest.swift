// ExportManifest: export.json, what an export says of itself (SessionsExport.swift writes it, SessionsImport.swift reads it), this
// install's id in it, and what cl_audit remembers of the exports made: the last one of each profile and the folder it went to.

import Foundation

// MARK: - the format

struct ExportManifest: Codable, Equatable {
    static let format = "cl_audit-export"
    struct Part: Codable, Equatable {
        var dir: String                     // "p1": the folder under profiles/
        var name: String                    // the profile's name
        var profile: String                 // its id
        var sessions: Int                   // transcripts
        var entries: Int                    // the window's Code-tab entries
        var tasks: Int
        var bytes: Int64
    }
    var format: String = ExportManifest.format
    var version = SessionsBackup.formatVersion          // 2: setup items (Claude Code's CLAUDE.md, skills …); version 1 files have none
    var created: Date
    var app: String                         // cl_audit's version
    var machine: String                     // InstallID: a random id of this cl_audit install (another Mac or this one, nothing else)
    var container: String                   // "zip" or "image"
    var keys: String                        // "left out" or "kept"
    var keysLeftOut: Int
    var keysKept: Int
    var parts: [Part]
    var bytes: Int64
    /// A move to another Mac (format 4): the parts keep the real account and organisation ids and the addresses, never fingerprints, so
    /// an import puts each entry and task back in its own account's folder. Only ever an encrypted disk image. nil: not a move.
    var move: Bool? = nil
    /// cl_audit's own profiles and settings (SessionsMove.swift, format 4): one file beside export.json, in an encrypted image only.
    var profiles: AppFile? = nil
    /// A move's code checklist (CodeChecklist.swift, format 5): each project's clone source, branch and what wasn't pushed or committed,
    /// code.json beside export.json, in a move's encrypted image only.
    var checklist: AppFile? = nil
    /// A move's side files (SessionsSide.swift, format 6): side.json beside export.json and the files under side/<part>/, in a move's
    /// encrypted image only.
    var side: AppFile? = nil
    /// The side files' bytes in all (side.json's own aside): what an import may unpack for them, beside the parts' bytes.
    var sideBytes: Int64? = nil

    struct AppFile: Codable, Equatable {
        var path: String                    // "cl_audit.json"
        var bytes: Int64
        var sha: String                     // SHA-256, hex
    }
}

/// Tells this Mac from another in an export: a random id made the first time and kept with cl_audit's preferences, not
/// derived from the Mac's name or anything else of it.
enum InstallID {
    static let key = "installID"
    static var current: String {
        if let s = BackupPrefs.store.string(forKey: key), s.range(of: #"^[0-9a-f]{32}$"#, options: .regularExpression) != nil { return s }
        let s = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        BackupPrefs.store.set(s, forKey: key)
        return s
    }
}

// MARK: - preferences (the last export, the last folder)

enum ExportPrefs {
    static func last(profile: String) -> (date: Date, bytes: Int64)? {
        guard let s = BackupPrefs.store.string(forKey: "exportLast.\(profile)") else { return nil }
        let p = s.split(separator: "|")
        guard p.count == 2, let t = Double(p[0]), let b = Int64(p[1]) else { return nil }
        return (Date(timeIntervalSince1970: t), b)
    }

    static func remember(profile: String, date: Date, bytes: Int64) {
        BackupPrefs.store.set("\(Int(date.timeIntervalSince1970))|\(bytes)", forKey: "exportLast.\(profile)")
    }

    static var folder: String? {
        get { BackupPrefs.store.string(forKey: "exportFolder") }
        set { BackupPrefs.store.set(newValue, forKey: "exportFolder") }
    }

    /// "Never exported. A file for another Mac or for keeping." / "Last exported 5 Nov · 5.5 GB"
    static func words(profile: String, now: Date = Date()) -> String {
        guard let l = last(profile: profile) else { return "Never exported. A file for another Mac or for keeping." }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = Calendar.current.component(.year, from: l.date) == Calendar.current.component(.year, from: now) ? "d MMM" : "d MMM yyyy"
        return "Last exported " + SessionsBackup.tight(f.string(from: l.date)) + " · " + SessionsBackup.sizeWords(l.bytes)
    }
}

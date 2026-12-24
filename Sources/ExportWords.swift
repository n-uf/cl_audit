// ExportWords: what the Export page says of the numbers.

import Foundation

/// The words of the Export page that come from the numbers (so a check can read them): the setup row, what is left out of it, the Found line.
enum ExportWords {
    private static func n(_ k: Int, _ one: String, _ many: String) -> String { "\(k) \(k == 1 ? one : many)" }

    /// The Code-tab files an export leaves out, in a line (nil: none): connection settings a zip leaves out; a file it can't
    /// read (UTF-16, say) out of a zip or an image (its ids couldn't be replaced), never out of a move, which keeps it as it is;
    /// one of 64 MB or more out of every export, a move too (never read).
    static func codeTabLeftOut(_ pv: SessionsExport.Preview?, image: Bool, move: Bool) -> String? {
        guard let p = pv else { return nil }
        let settings = !image && p.connections > 0 ? "Connection settings in \(n(p.connections, "Code-tab entry", "Code-tab entries")) need the encrypted disk image: left out of a zip." : ""
        let unread = move ? 0 : p.unreadable
        let cant = unread > 0 ? "\(n(unread, "Code-tab file", "Code-tab files")) it can't read \(unread == 1 ? "is" : "are") left out." : ""
        let big = p.tooBig > 0 ? "\(n(p.tooBig, "Code-tab file", "Code-tab files")) of 64 MB or more \(p.tooBig == 1 ? "is" : "are") left out\(move ? " of the move too" : "")." : ""
        let line = [settings, cant, big].filter { !$0.isEmpty }.joined(separator: " ")
        return line.isEmpty ? nil : line
    }

    /// "CLAUDE.md, 23 skills, 4 agents, 6 commands" (what goes in: a zip leaves out settings.json, its scripts and the marketplaces).
    static func setupWords(_ pv: SessionsExport.Preview?, setup: Bool, image: Bool) -> String {
        guard let p = pv else { return "counting…" }
        let sp = p.setup
        if sp.units.isEmpty { return sp.linked.isEmpty ? "none" : "none carried (see below)" }
        if !setup { return "left out" }
        var plainExtra = Setup.Extra(); plainExtra.plugins = sp.extra.plugins          // (the plugin list is carried in a zip; only the marketplaces file is held back)
        return image ? Setup.words(sp.counts, extra: sp.extra)
            : (sp.plain.total == 0 ? "none: only settings.json and the like, which need the encrypted disk image" : Setup.words(sp.plain, extra: plainExtra))
    }

    /// What is left out and why: sensitive setup in a zip, links (and where they point: on this page only), what points outside the folder.
    static func setupNotes(_ pv: SessionsExport.Preview?, setup: Bool, image: Bool) -> [String] {
        guard let p = pv else { return [] }
        let sp = p.setup
        var out: [String] = []
        if setup, !image, let w = Setup.sensitiveWords(sp.sensitive, held: sp.held, unknown: sp.hooksUnknown) {
            out.append("\(w) \(sp.sensitive.total + sp.held.total == 1 ? "needs" : "need") the encrypted disk image: left out of a zip")
        }
        if setup, image, sp.envBlanked {
            out.append("settings.json comes with its env values blank (the names stay): backups don't keep those values. Export the profile as it is now to carry them.")
        }
        if setup, image, !sp.keysBlanked.isEmpty {
            let names = sp.keysBlanked.prefix(4).joined(separator: ", ") + (sp.keysBlanked.count > 4 ? ", …and \(sp.keysBlanked.count - 4) more" : "")
            out.append("settings.json comes with \(sp.keysBlanked.count == 1 ? "a value" : "\(sp.keysBlanked.count) values") blank where a backup found a key (\(names)). Export the profile as it is now to carry the keys.")
        }
        if setup, image, !sp.hooksDropped.isEmpty || !sp.rulesDropped.isEmpty {
            let k = sp.hooksDropped.count + sp.rulesDropped.count
            let names = (sp.hooksDropped + sp.rulesDropped).prefix(4).joined(separator: ", ") + (k > 4 ? ", …and \(k - 4) more" : "")
            out.append("settings.json comes without \(k == 1 ? "a hook or permission rule" : "\(k) hooks and permission rules") that held a key (\(names)): a backup doesn't keep one. Export the profile as it is now to carry \(k == 1 ? "it" : "them").")
        }
        if setup, image, !sp.keysLeftOut.isEmpty {
            out.append("\(sp.keysLeftOut.prefix(4).joined(separator: ", "))\(sp.keysLeftOut.count > 4 ? ", …" : "") held a key and isn't in the backup, so the image lacks \(sp.keysLeftOut.count == 1 ? "it" : "them"): export the profile as it is now to carry \(sp.keysLeftOut.count == 1 ? "it" : "them").")
        }
        if !sp.linked.isEmpty {
            let shown = sp.linked.prefix(3).map { "\($0.label) points to \(tilde($0.target))" }.joined(separator: ", ")
            out.append("\(n(sp.linked.count, "link", "links")) left out, never followed: \(shown)" + (sp.linked.count > 3 ? ", …" : ""))
        }
        out += sp.outside.prefix(3).map { $0 }
        if sp.outside.count > 3 { out.append("…and \(sp.outside.count - 3) more outside the folder, not carried") }
        if sp.leftOutBuild > 0 { out.append("\(sp.leftOutBuild) version-history and build leftovers (.git, node_modules, .DS_Store …) left out") }
        // the walk's cut units, hard links and sign-in names: each said for what it is
        let cutSuffix = " (\(Setup.cutWords))"
        let whole = sp.leftOutNames.filter { $0.hasSuffix(cutSuffix) }.map { String($0.dropLast(cutSuffix.count)) }
        let hard = sp.leftOutNames.filter { $0.hasSuffix(Setup.hardLinkWords) }.map { String($0.dropLast(Setup.hardLinkWords.count)) }
        let signIn = sp.leftOutNames.filter { !$0.hasSuffix(cutSuffix) && !$0.hasSuffix(Setup.hardLinkWords) && $0 != Setup.settingsTooBig }
        if sp.leftOutNames.contains(Setup.settingsTooBig) { out.append("settings.json is over 8 MB: left out, with the scripts its hooks run (an import refuses one that big)") }
        if !signIn.isEmpty { out.append("\(n(signIn.count, "file", "files")) with a sign-in name left out: \(signIn.prefix(2).joined(separator: ", "))") }
        if !whole.isEmpty {
            let what = whole.allSatisfy { $0.hasPrefix("skills/") } ? n(whole.count, "skill", "skills") : n(whole.count, "skill or folder", "skills or folders")
            out.append("\(what) left out whole: too many files or folders nested too deep (\(whole.prefix(2).joined(separator: ", "))\(whole.count > 2 ? ", …" : ""))")
        }
        if !hard.isEmpty { out.append("\(n(hard.count, "file", "files")) left out: \(hard.count == 1 ? "a hard link" : "hard links") (\(hard.prefix(2).joined(separator: ", "))\(hard.count > 2 ? ", …" : ""))") }
        return out
    }

    /// The MCP settings row: the MCP servers of the window's claude_desktop_config.json (nothing else of it) and, for a zip, the line
    /// that says they need the encrypted disk image.
    static func mcpWords(_ pv: SessionsExport.Preview?, image: Bool) -> (value: String, note: String?) {
        guard let p = pv else { return ("counting…", nil) }
        if p.windowLeftOut { return ("left out: the window is open", nil) }
        let c = p.config
        if !c.present {
            if let why = c.leftOut { return ("claude_desktop_config.json left out (\(why))", nil) }
            return (c.fromBackup ? "none: backups don't keep the window's MCP settings; export the profile as it is now to carry them" : "none", nil)
        }
        let names = c.servers.prefix(4).joined(separator: ", ") + (c.servers.count > 4 ? ", …" : "")
        if image {
            let servers = c.servers.isEmpty ? "the window's MCP servers" : n(c.servers.count, "MCP server", "MCP servers") + " (" + names + ")"
            return ("\(servers): in the encrypted disk image", nil)
        }
        let which = c.servers.isEmpty ? "its servers" : "\(n(c.servers.count, "server", "servers")): \(names)"
        return ("left out of a zip", "A zip leaves out the window's MCP settings (\(which)): they can hold keys no scan can find. Choose the encrypted disk image to carry them.")
    }

    /// The image's MCP settings are scrubbed like the window's other files.
    /// (Information, not a warning: the preview can't tell whether the scrub will change anything in them.)
    static let fingerprintNote = "Addresses and account ids cl_audit knows are replaced by fingerprints in these settings, as everywhere in an export. A server that uses one needs it put back by hand after the import."
    static func mcpInfo(_ pv: SessionsExport.Preview?, image: Bool) -> String? {
        guard image, let p = pv, !p.windowLeftOut, p.config.present else { return nil }
        return fingerprintNote
    }

    /// The Claude window row's line about the scheduled tasks: they travel with their prompts and come back paused.
    static func tasksNote(_ pv: SessionsExport.Preview?) -> String? {
        guard let p = pv, !p.windowLeftOut, p.tasks > 0 else { return nil }
        let with = min(p.tasksWithPrompt, p.tasks), without = p.tasks - with
        let tasks = n(p.tasks, "scheduled task", "scheduled tasks")
        let head = without == 0 ? "\(tasks) with \(p.tasks == 1 ? "its prompt" : "their prompts")"
            : "\(tasks), \(with) with \(with == 1 ? "its" : "their") prompt (\(without == 1 ? "one" : "those") without it can't be imported)"
        return head + ". An import adds them only if you pick Add them, and they come paused."
    }

    /// The window files named like a Code-tab entry that aren't one (a name that isn't an id, a .json.tmp left mid-write …):
    /// left out, said.
    static func notEntriesNote(_ pv: SessionsExport.Preview?) -> String? {
        guard let p = pv, !p.windowLeftOut else { return nil }
        return notEntriesWords(p.notEntries)
    }

    /// The same line once the file is made: what it actually left out (the result page repeats it).
    static func notEntriesDone(_ o: SessionsExport.Outcome) -> String? { notEntriesWords(o.notEntriesLeftOut) }

    private static func notEntriesWords(_ k: Int) -> String? {
        guard k > 0 else { return nil }
        return "\(n(k, "file", "files")) left out: named like a Code-tab entry, but not \(k == 1 ? "a Code-tab session" : "Code-tab sessions")."
    }

    /// The "cl_audit's profiles" row: each exported profile's record (name, look, Dock place, accounts) and cl_audit's General and backup
    /// settings. They name addresses and accounts, so only the encrypted disk image carries them.
    static func profilesWords(count: Int, names: [String], on: Bool, image: Bool) -> (value: String, note: String?) {
        if !on { return ("left out", nil) }
        if !image { return ("left out of a zip", "A zip leaves out cl_audit's profiles and settings (names, accounts and their addresses): choose the encrypted disk image to carry them.") }
        let list = names.prefix(4).joined(separator: ", ") + (names.count > 4 ? ", …" : "")
        return ("\(n(count, "profile", "profiles")) (\(list)): accounts, looks, Dock places, and cl_audit's General and backup settings. Carried in the encrypted disk image only.", nil)
    }

    /// The Move row: what a move carries and why only the encrypted image can.
    static func moveWords(_ on: Bool) -> String {
        on ? "On: your accounts keep their real identifiers and email addresses, so the new Mac can put each Code-tab entry and scheduled task back under the right account. That is why a move is always a password-protected disk image, never a plain zip."
           : "Not a move: accounts appear only as fingerprints."
    }

    /// Under the Move row while it is on: sign-ins never travel.
    static let signInsLine = "Sign-ins don't travel. On the new Mac you sign in again to each account (Accounts ▸ Sign in with another account…)."

    /// "5 sessions and 1 skill hold keys: 3 GitHub tokens, 1 private key": the sessions and the setup units (a skill, CLAUDE.md …) together.
    static func foundWords(_ pv: SessionsExport.Preview?) -> String {
        guard let p = pv else { return "scanning the transcripts…" }
        if p.keyed == 0 { return "None found in the transcripts" + (p.setup.isEmpty ? "" : " or the setup") }
        var merged = p.keyKinds
        for (k, v) in p.setup.keyKinds { merged[k, default: 0] += v }
        let kinds = merged.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.rawValue < $1.key.rawValue }.map { "\($0.value) \($0.key.words)" }.joined(separator: ", ")
        var things: [String] = []
        if p.keyedSessions > 0 { things.append(n(p.keyedSessions, "session", "sessions")) }
        if !p.setup.keyedUnits.isEmpty { things.append(Setup.words(Setup.Counts(p.setup.keyedUnits))) }
        let total = p.keyedSessions + p.setup.keyedUnits.count
        if things.isEmpty { return "\(n(p.keyedFiles, "other file holds", "other files hold")) keys" + (kinds.isEmpty ? "" : ": " + kinds) }
        var s = things.joined(separator: " and ") + (total == 1 ? " holds" : " hold") + " keys"
        if !kinds.isEmpty { s += ": " + kinds }
        if p.keyedFiles > 0 { s += " · \(n(p.keyedFiles, "other file", "other files")) too" }
        return s
    }
}

// SetupRow: the "Claude Code setup" row of What happens, for an import and for a restore (ImportPage.swift, RestorePage.swift).
// What the backup holds of CLAUDE.md, skills, agents, commands, output styles, keybindings, settings.json (with the commands its hooks
// run), the scripts it points to and the plugin list, each unit New / Already here / Different here: left out unless asked, never
// over or into what is here, never through a link (SessionsRestoreSetup.swift has the rules).
// Here: the row's words and what it says of a plan. The row itself is audit_ui's (ComingRows.swift).

import audit_ui
import Foundation

extension SetupRow {
    /// (From any thread: a backup and an export name what they left out with it.)
    nonisolated static func title(_ u: Setup.Unit) -> String {
        switch u.kind {
        case .claude: return "CLAUDE.md"
        case .include: return "included file \(u.name)"
        case .skill: return "skill \(u.name)"
        case .agent: return "agent \(u.name)"
        case .command: return "command \(u.name)"
        case .style: return "output style \(u.name)"
        case .keybindings: return "keybindings.json"
        case .settings: return "settings.json"
        case .script: return "script \(u.name)"
        case .plugins: return "the plugin list"
        case .marketplaces: return "the plugin marketplaces"
        case .task: return "scheduled task \(u.name)'s prompt"
        }
    }

    /// A plain backup's settings.json: what its env values are.
    static let envBlankedWords = "Backups don't keep the values in settings.json's env section: this one has the names with blank values. The values travel only in an encrypted export of the profile as it is now."

    /// "apiKeyHelper, permissions.allow[2], …and 3 more": where a value held a key (names only).
    private static func listed(_ names: [String], shown: Int = 4) -> String {
        names.prefix(shown).joined(separator: ", ") + (names.count > shown ? ", …and \(names.count - shown) more" : "")
    }

    /// A plain backup's settings.json: where a value looked like a key (the Export page's scan) and was blanked.
    static func keysBlankedWords(_ names: [String]) -> String {
        "settings.json held \(names.count == 1 ? "a key" : "\(names.count) keys") (\(listed(names))): left blank in backups, the names stay. A key travels only in an encrypted export of the profile as it is now."
    }

    /// What a plain backup left out because it held a key.
    static func keysLeftOutWords(_ names: [String]) -> String {
        "\(listed(names)) held a key: left out of backups; \(names.count == 1 ? "it travels" : "they travel") only in the encrypted export of the profile as it is now."
    }

    /// Hooks of settings.json a plain backup dropped whole (a hook is never blanked: Claude Code would ignore the whole file).
    static func hooksDroppedWords(_ names: [String]) -> String {
        "\(names.count == 1 ? "a hook held a key" : "\(names.count) hooks held a key"): left out of backups (\(listed(names))); \(names.count == 1 ? "it travels" : "they travel") only in the encrypted export of the profile as it is now."
    }

    /// Permission rules a plain backup dropped.
    static func rulesDroppedWords(_ names: [String]) -> String {
        "\(names.count == 1 ? "a permission rule held a key" : "\(names.count) permission rules held a key"): left out of backups (\(listed(names))); \(names.count == 1 ? "it travels" : "they travel") only in the encrypted export of the profile as it is now."
    }

    private static func settingsStatus(_ sp: SessionsRestore.SetupPlan) -> SessionsRestore.SetupPlan.Status? {
        sp.entries.first { $0.unit == Setup.Unit(kind: .settings, name: "settings.json") }?.status
    }

    /// The line for scripts added without the execute bit (their settings.json isn't added by this run), true to why: the same
    /// settings.json is already here (it does call them), a different one stays, or there is none to add.
    static func execManualWords(_ sp: SessionsRestore.SetupPlan, imported: Bool) -> String {
        let k = sp.execManual.count, it = k == 1 ? "it" : "them", scripts = "\(k) \(k == 1 ? "script" : "scripts")"
        switch settingsStatus(sp) {
        case .same?:
            return "\(scripts) added, not executable: your settings.json already calls \(it). Make \(it) executable yourself (Terminal: chmod u+x) or \(k == 1 ? "its hook fails" : "their hooks fail")."
        case nil:
            return "\(scripts) added but not runnable: the \(imported ? "file" : "backup") has no settings.json, so nothing calls \(it). Make \(it) executable yourself only if you add hooks for \(it) to your settings.json."
        case .blocked?:
            return "\(scripts) added but not runnable: settings.json can't be added here, so nothing calls \(it). Make \(it) executable yourself only if you add the hooks to your settings.json."
        default:
            return "\(scripts) added but not runnable: your settings.json here stays, so nothing calls \(it). Make \(it) executable yourself only if you add the hooks to it."
        }
    }

    /// The key that shows what the hooks run: the hide key keeps the caveat when settings.json isn't added, so the commands never
    /// show without the line saying they won't run.
    static func hooksKey(_ sp: SessionsRestore.SetupPlan, imported: Bool) -> (show: String, hide: String) {
        switch settingsStatus(sp) {
        case .new?: return ("What its hooks and status line run", "Hide what they run")
        case .same?: return ("What its hooks run (the same settings.json is already here)", "Hide what they run")
        case .blocked?: return ("What the \(imported ? "file" : "backup")'s hooks would run (not added: settings.json can't be added here)", "Hide (not added: settings.json can't be added here)")
        default: return ("What the \(imported ? "file" : "backup")'s hooks would run (not added: settings.json here stays)", "Hide (not added: settings.json here stays)")
        }
    }

    /// One header per status, one unit a line under it: "New:", "  skill foo", "Already here:", "  agent x", "Different here (stays as it is):" …
    private static func listLines(_ sp: SessionsRestore.SetupPlan) -> [String] {
        var out: [String] = []
        for (label, status) in [("New", SessionsRestore.SetupPlan.Status.new), ("Already here", .same), ("Different here (stays as it is)", .different)] {
            let list = sp.entries(status)
            if list.isEmpty { continue }
            out.append(label + ":")
            for e in list { out.append("  " + title(e.unit) + (e.files > 1 ? " (\(e.files) files)" : "")) }
        }
        let blocked = sp.blocked
        if !blocked.isEmpty {
            out.append("Can't be added:")
            for e in blocked { if case .blocked(let why) = e.status { out.append("  \(title(e.unit)): \(why)") } }
        }
        return out
    }

    /// `home` as `~` where it is a whole path's start: followed by `/`, the end, a space or a quote (never `/Users/ann` inside
    /// `/Users/anna/x`), and not in the middle of a longer word.
    static func tildeHome(_ s: String, home: String) -> String {
        guard !home.isEmpty, home != "/" else { return s }
        let pattern = "(?<![\\w/.~-])" + NSRegularExpression.escapedPattern(for: home) + "(?=/|$|[\\s\"'`;|&):,=<>}\\]])"
        guard let re = try? NSRegularExpression(pattern: pattern) else { return s }
        return re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "~")
    }

    /// `choose`: the choice (nil on a page that only shows it).
    init(entry: AccountEntry, runner: RestoreRunner, imported: Bool, choose: ((Bool) -> Void)? = nil) {
        self.init(live: LiveValue([runner]) { Self.value(runner, imported: imported, chooses: choose != nil) }, choose: choose)
    }

    private static func value(_ runner: RestoreRunner, imported: Bool, chooses: Bool) -> ComingValue? {
        let whose = imported ? "file" : "backup"
        guard let sp = runner.plan?.setup, sp.present || !sp.leftOutAtSource.isEmpty || !sp.keysLeftOut.isEmpty else {
            guard runner.plan != nil, !imported || runner.manifest.map({ $0.version < 2 }) == true else { return nil }
            return ComingValue(label: "Claude Code setup", parts: [.value("not in this \(whose)")])
        }
        let undone = runner.phase == .undone
        var parts: [ComingValue.Part] = []
        func small(_ s: String) { parts.append(.small(s)) }
        func caution(_ s: String) { parts.append(.small(s, caution: true)) }
        if undone, let r = runner.receipt {
            parts.append(.value(r.setupAdded.isEmpty ? "none were added" : "\(r.setupAdded.count): were added, and taken away again"))
        } else if let r = runner.receipt, runner.phase == .done || runner.phase == .sidebar {
            parts.append(.value(r.setupAdded.isEmpty ? "none added (\(sp.leftOut ? "left out" : "nothing new"))" : "added: \(r.setupAdded.prefix(6).joined(separator: ", "))" + (r.setupAdded.count > 6 ? ", …" : "")))
        } else if sp.isEmpty {
            parts.append(.value("nothing the setup could add"))
        } else if sp.leftOut {
            parts.append(.value("\(Setup.words(sp.counts, extra: sp.extra)): left out"))
        } else {
            parts.append(.value(sp.newEntries.isEmpty ? "nothing is new here: nothing to add" : "\(Setup.words(sp.newCounts, extra: sp.extra)): added"))
        }
        if !undone, runner.phase == .ready, !sp.isEmpty, chooses {
            parts.append(.choice(leave: "Leave them out", add: "Add them", adding: !sp.leftOut))
            let nw = sp.newEntries.count, same = sp.entries(.same).count, diff = sp.entries(.different).count
            small("\(nw) new here · \(same) already here · \(diff) different here (\(diff == 1 ? "stays as it is" : "they stay as they are"))" + (sp.blocked.isEmpty ? "" : " · \(sp.blocked.count) can't be added"))
        }
        if !undone {
            // (what a plan holds before the choice is what adding would do: said as such while they are left out)
            if !sp.execNames.isEmpty { small((sp.leftOut ? "If added: " : "") + "\(sp.execNames.count) \(sp.execNames.count == 1 ? "script" : "scripts") made executable (owner only), only inside what this adds") }
            if !sp.leftOut, !sp.execManual.isEmpty { caution(execManualWords(sp, imported: imported)) }
            if sp.envBlanked { caution(envBlankedWords) }
            if !sp.keysBlanked.isEmpty { caution(keysBlankedWords(sp.keysBlanked)) }
            if !sp.hooksDropped.isEmpty { caution(hooksDroppedWords(sp.hooksDropped)) }
            if !sp.rulesDropped.isEmpty { caution(rulesDroppedWords(sp.rulesDropped)) }
            if !sp.keysLeftOut.isEmpty { caution(keysLeftOutWords(sp.keysLeftOut)) }
            if !sp.settingsDiffer.isEmpty { caution("settings.json here stays as it is; the one in the \(whose) differs in \(sp.settingsDiffer.prefix(6).joined(separator: ", "))") }
        }
        sp.notes.forEach(caution)
        sp.missingPaths.prefix(5).forEach(caution)
        if !sp.leftOutAtSource.isEmpty { small("Not in the \(whose): \(sp.leftOutAtSource.prefix(4).joined(separator: ", "))" + (sp.leftOutAtSource.count > 4 ? ", …" : "")) }
        if !sp.isEmpty { parts.append(.list(.init(id: "units", show: "Show the list", hide: "Hide the list", lines: listLines(sp), wrap: false))) }
        if !sp.hooks.isEmpty {
            let key = hooksKey(sp, imported: imported)
            // (a command as the person reads it: this Mac's home folder as `~`, and whole)
            parts.append(.list(.init(id: "hooks", show: key.show, hide: key.hide, lines: sp.hooks.map { tildeHome($0, home: NSHomeDirectory()) })))
        }
        return ComingValue(label: "Claude Code setup", info: "CLAUDE.md and what it includes, skills, agents, commands, output styles, keybindings, settings.json with the scripts its hooks point to, and the plugin list, in the \(whose). Left out unless you add them: \(imported ? "a file can't prove it was made for a move, and hooks run commands on their own" : "a skill missing now was most likely deleted on purpose"). Adding brings only what is missing here, as new files: nothing that is there is replaced, nothing is written into a skill folder that exists, and nothing through a link. Undo is meant to take back what was added; it may not bring everything back.", parts: parts)
    }
}

// ToolCatalog: what Settings does to the non-Claude tool profiles, apart from any page or model: how one is named beside a
// Claude profile, which folder is whose, the changes written to tools.json, and where each stands in the one order of all
// profiles. Nothing here reads or writes accounts.json, opens a tool's sign-in file or starts a program.
// Foundation and Darwin only, so a check compiles it with the store alone.

import Darwin
import Foundation

/// How a tool profile is told from a Claude one where both are named by one string (the Settings tiles, the open page). A
/// Claude profile's id never holds a ":" (`Store.newID`).
enum ToolKeys {
    static let prefix = "tool:"
    static func key(_ id: String) -> String { prefix + id }
    /// The tool profile's id in `key`, or nil when it names none.
    static func id(_ key: String?) -> String? {
        guard let key, key.hasPrefix(prefix) else { return nil }
        return String(key.dropFirst(prefix.count))
    }
}

// MARK: - Folders

/// Why a folder can't be a tool profile's.
enum ToolFolderProblem: Error, Equatable, Sendable {
    case notFound
    case notFolder
    /// Another user's, or one its group or others can write to: the collector would refuse it.
    case notSafe
    /// Another profile of the same program has it (its name).
    case taken(String)

    var words: String {
        switch self {
        case .notFound: return "That folder isn't there."
        case .notFolder: return "That is not a folder."
        case .notSafe: return "That folder isn't safe to read: it must be yours, and nobody else may write to it."
        case .taken(let name): return "That folder is already the profile “\(name)”."
        }
    }
}

enum ToolFolderRules {
    /// The folder as it really is (every link and `..` followed by the system), or nil when it isn't there.
    static func real(_ path: String) -> String? {
        guard path.hasPrefix("/"), !path.utf8.contains(0), let resolved = Darwin.realpath(path, nil) else { return nil }
        defer { Darwin.free(resolved) }
        return String(cString: resolved)
    }

    /// The folder the account is read from: Antigravity's is its home, whichever of that home's folders is named.
    static func accountFolder(provider: ProviderKind, folder: String) -> String {
        let path = real(folder) ?? ToolLexicalPath.normalize(folder) ?? folder
        guard provider == .antigravity else { return path }
        let home = ToolMigrationPlanner.antigravityHome(path)
        return real(home) ?? home
    }

    /// What the system says is at `path`, links followed; nil: nothing.
    private static func file(_ path: String) -> Darwin.stat? {
        var st = Darwin.stat()
        return Darwin.fstatat(AT_FDCWD, path, &st, 0) == 0 ? st : nil
    }

    /// One folder under two spellings (a disk that ignores case keeps the spelling asked for).
    static func same(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard let x = file(a), let y = file(b) else { return false }
        return ToolDirectorySecurity.isSameFile(x, y)
    }

    /// The profile of `provider` other than `excluding` that reads `folder`'s account.
    static func holder(provider: ProviderKind, folder: String, among profiles: [ToolProfileEntry], excluding id: String? = nil) -> ToolProfileEntry? {
        let wanted = accountFolder(provider: provider, folder: folder)
        return profiles.first { $0.id != id && $0.provider == provider && same(accountFolder(provider: provider, folder: $0.folder), wanted) }
    }

    /// The folder to keep for a new or a changed profile: resolved, verified as the collector will open it, and no other
    /// profile's.
    static func check(provider: ProviderKind, folder: String, among profiles: [ToolProfileEntry], excluding id: String? = nil)
        -> Result<String, ToolFolderProblem> {
        guard let path = real(folder) else { return .failure(.notFound) }
        do {
            let opened = try ToolDirectorySecurity.openVerifiedOwnedDirectory(at: path)
            _ = Darwin.close(opened.fd)
        } catch ToolDirectorySecurityError.notDirectory {
            return .failure(.notFolder)
        } catch {
            return .failure(.notSafe)
        }
        if let other = holder(provider: provider, folder: path, among: profiles, excluding: id) { return .failure(.taken(other.name)) }
        return .success(path)
    }

    /// Codex has written sessions under this folder (looked for by name, nothing in it is opened).
    static func hasSessions(_ folder: String) -> Bool {
        file(folder + "/sessions").map { ($0.st_mode & S_IFMT) == S_IFDIR } ?? false
    }
}

// MARK: - Changes to tools.json

enum ToolCatalogError: Error, Equatable, Sendable, CustomStringConvertible {
    case folder(ToolFolderProblem)
    case notATool
    case duplicateID
    case unknownProfile

    var description: String {
        switch self {
        case .folder(let why): return why.words
        case .notATool: return "Only a Codex or an Antigravity profile can be added here."
        case .duplicateID: return "A profile with this identifier is already there."
        case .unknownProfile: return "The profile isn't there any more."
        }
    }
}

/// The writes Settings makes, each on the file as it is now, under its lock.
enum ToolCatalogEditor {
    /// Adds a profile the person made: its folder resolved and checked under the lock, its program no longer counted as
    /// dismissed.
    static func add(_ entry: ToolProfileEntry, to store: ToolProfilesStore) throws -> (document: ToolProfilesDocument, added: ToolProfileEntry) {
        guard entry.provider.isKnown, !entry.provider.isClaude else { throw ToolCatalogError.notATool }
        var added = entry
        let document = try store.edit { latest in
            guard !latest.profiles.contains(where: { $0.id.lowercased() == entry.id.lowercased() }) else { throw ToolCatalogError.duplicateID }
            switch ToolFolderRules.check(provider: entry.provider, folder: entry.folder, among: latest.profiles) {
            case .failure(let why): throw ToolCatalogError.folder(why)
            case .success(let path): added.folder = path
            }
            latest.dismissedDefaults.removeAll { $0 == entry.provider.rawValue }
            latest.profiles.append(added)
        }
        return (document, added)
    }

    static func edit(_ id: String, in store: ToolProfilesStore, _ change: (inout ToolProfileEntry) -> Void) throws -> ToolProfilesDocument {
        try store.edit { latest in
            guard let i = latest.profiles.firstIndex(where: { $0.id == id }) else { throw ToolCatalogError.unknownProfile }
            change(&latest.profiles[i])
        }
    }

    /// Another folder for a profile: checked as a new one's. The store lets go of what was read from the old one; the
    /// leave to run `agy` was for the old Antigravity home, so another home has to be allowed again.
    static func setFolder(_ folder: String, of id: String, in store: ToolProfilesStore) throws -> ToolProfilesDocument {
        try store.edit { latest in
            guard let i = latest.profiles.firstIndex(where: { $0.id == id }) else { throw ToolCatalogError.unknownProfile }
            let old = latest.profiles[i]
            switch ToolFolderRules.check(provider: old.provider, folder: folder, among: latest.profiles, excluding: id) {
            case .failure(let why): throw ToolCatalogError.folder(why)
            case .success(let path):
                guard path != old.folder else { return }
                if old.provider == .antigravity, !ToolFolderRules.same(ToolFolderRules.accountFolder(provider: old.provider, folder: old.folder),
                                                                       ToolFolderRules.accountFolder(provider: old.provider, folder: path)) {
                    latest.profiles[i].probeConsent = false
                }
                latest.profiles[i].folder = path
            }
        }
    }

    /// Takes the profile out of tools.json with its reading; its folder is left as it is.
    static func remove(_ id: String, from store: ToolProfilesStore) throws -> ToolProfilesDocument {
        try store.removeProfile(id: id, recordDismissedDefault: true)
    }
}

// MARK: - The one order

/// The order of all profiles is kept as `accounts.json`'s own order for Claude's and `position` for the tools'.
enum ToolOrder {
    private static func catalogID(_ tool: ToolProfileEntry) -> CatalogProfileID { CatalogProfileID(provider: tool.provider, localID: tool.id) }

    /// `tools` in the order `wanted` names them, each placed so that `ProfileCatalog.merge` of them with `claude` (in
    /// `wanted`'s order) gives `wanted` back. A placement changes only when the merge would not: a tool before every Claude
    /// profile is at the start, one after all of them at the end, and one between stands after the Claude profile before it
    /// (so removing a tool moves no other).
    static func placing(_ wanted: [CatalogProfileID], claude: [ClaudeProfileSummary], tools: [ToolProfileEntry]) -> [ToolProfileEntry] {
        let rank = Dictionary(wanted.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        func place(_ id: CatalogProfileID) -> Int { rank[id] ?? Int.max }
        let sorted = tools.enumerated().sorted { a, b in
            (place(catalogID(a.element)), a.offset) < (place(catalogID(b.element)), b.offset)
        }.map(\.element)
        let claudeSorted = claude.enumerated().sorted { a, b in
            (place(CatalogProfileID(provider: .claude, localID: a.element.id)), a.offset)
                < (place(CatalogProfileID(provider: .claude, localID: b.element.id)), b.offset)
        }.map(\.element)
        if ProfileCatalog.merge(claudeProfiles: claudeSorted, toolProfiles: sorted).map(\.id) == wanted { return sorted }

        var out = sorted
        let lastClaude = wanted.lastIndex { $0.provider == .claude }
        var before: CatalogProfileID?
        for (i, id) in wanted.enumerated() {
            if id.provider == .claude { before = id; continue }
            guard let k = out.firstIndex(where: { catalogID($0) == id }) else { continue }
            let position: ToolProfilePosition
            if let lastClaude, i < lastClaude { position = before.map { .after($0.rawValue) } ?? .start } else { position = .end }
            if out[k].position != position { out[k].position = position }
        }
        return out
    }
}

// MARK: - A profile being added

/// ＋ Add profile ▸ Codex or Antigravity: what is chosen so far. Not in tools.json until it is added.
struct NewToolDraft: Equatable, Sendable {
    var provider: ProviderKind
    var name: String
    /// The icon label as typed; nil: the program's own.
    var customLabel: String?
    var accent: String
    /// The folder chosen, as the system resolves it; nil: none yet.
    var folder: String?
    /// The `agy` picked by hand; nil: found by itself.
    var agyPath: String?
    var consent = false
    /// Why the last pick was refused.
    var problem: String?

    static func defaultLabel(_ provider: ProviderKind) -> String { provider == .antigravity ? "AGY" : "CDX" }
    var label: String { customLabel.flatMap { $0.isEmpty ? nil : $0 } ?? Self.defaultLabel(provider) }

    /// Where the program keeps its files by itself, under `home`.
    static func usualFolder(_ provider: ProviderKind, home: String) -> String { provider == .antigravity ? home : home + "/.codex" }

    /// A draft with a free name, the next unused colour and the usual folder when no profile has it.
    static func make(_ provider: ProviderKind, takenNames: [String], usedAccents: [String], tools: [ToolProfileEntry], home: String) -> NewToolDraft {
        let taken = Set(takenNames.map { $0.lowercased() })
        var name = provider.displayName, n = 2
        while taken.contains(name.lowercased()) { name = "\(provider.displayName) \(n)"; n += 1 }
        var folder: String?
        if case .success(let path) = ToolFolderRules.check(provider: provider, folder: usualFolder(provider, home: home), among: tools) { folder = path }
        return NewToolDraft(provider: provider, name: name, accent: ToolMigrationPlanner.nextUnusedAccent(usedAccents: usedAccents), folder: folder)
    }

    /// Why it can't be added yet, or nil.
    func wait(takenNames: [String], tools: [ToolProfileEntry]) -> String? {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.isEmpty { return "Name the profile first." }
        if takenNames.contains(where: { $0.lowercased() == typed.lowercased() }) { return "Another profile has this name." }
        guard let folder else { return "Choose a folder first." }
        if case .failure(let why) = ToolFolderRules.check(provider: provider, folder: folder, among: tools) { return why.words }
        return nil
    }

    /// The profile as it is added (`ToolMigrationPlanner.makeManualProfile`'s defaults: alerts on, no Dock or menu bar
    /// icon).
    func entry(tools: [ToolProfileEntry]) throws -> ToolProfileEntry {
        guard let folder else { throw ToolCatalogError.folder(.notFound) }
        return try ToolMigrationPlanner.makeManualProfile(
            provider: provider, name: name.trimmingCharacters(in: .whitespacesAndNewlines), label: label, folder: folder,
            agyPath: provider == .antigravity ? agyPath : nil, probeConsent: provider == .antigravity && consent,
            accent: accent, existingProfiles: tools)
    }
}

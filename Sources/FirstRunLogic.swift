// The first-run page's logic: who sees it, its steps, what it offers and proposes (no views and no model: the checks drive it). The page's
// story, the model's part and what the page is given are in FirstRun.swift.

import AddressPrivacy
import Foundation
import ProfileCore

/// What has been picked on the first-run page so far.
struct FirstRunDraft: Equatable {
    var folder: String?             // the Claude Code folder whose account becomes the profile
    var signInDir: String?          // the folder Sign in… uses
    var signInAsked: Date?          // when Terminal was opened for it
    var seatAtAsk: Seat?            // what the folder was signed in to then: a new sign-in is another account than this
    var email = ""                  // optional: filled into Claude Code's sign-in
    var name = ""
    var nameEdited = false
    var color: TileColor = .purple
    var problem: String?

    var waiting: Bool { folder == nil && signInAsked != nil }
}

enum FirstRun {
    enum Step: Int { case claudeCode = 1, account, name }

    /// The profile cl_audit 26.11.1 made by itself on a fresh install.
    static var implicitMain: AccountEntry { AccountEntry(id: "main", name: "main", label: "MAIN", configDir: "~/.claude") }

    /// That profile as it was made: nothing changed in it, no standby account, and ~/.claude isn't signed in. A "main"
    /// someone renamed, restyled or signed in to is a profile they use.
    /// `signedInCounts: false` leaves the sign-in out (the page is already up: a sign-in landing in ~/.claude from it
    /// must not take the page away before Done).
    static func isImplicitMain(_ e: AccountEntry, signedInCounts: Bool = true) -> Bool {
        e == implicitMain && (!signedInCounts || Account.signedInSeat(configDir: "~/.claude") == nil)
    }

    /// The first-run page is for: no profile at all, or only the implicit "main".
    static func needed(_ list: [AccountEntry], signedInCounts: Bool = true) -> Bool {
        list.isEmpty || (list.count == 1 && isImplicitMain(list[0], signedInCounts: signedInCounts))
    }

    static func step(claude: Bool, draft: FirstRunDraft) -> Step {
        if !claude { return .claudeCode }
        return draft.folder == nil ? .account : .name
    }

    /// A Claude Code folder that is signed in, offered in step 2.
    struct FoundFolder: Equatable, Identifiable {
        var path: String
        var email: String
        var detail: String          // "Max · Personal"
        var id: String { path }
    }

    /// The first profile is the default one: Claude Code's default folder ~/.claude with the usual Claude app. So the only
    /// folder offered here is ~/.claude, when it is signed in (address and ids only, never the sign-in itself); another
    /// account's folder (~/.claude-*) is found later by itself (AccountList), or made a profile with New profile.
    static func foundFolders(folders: [FolderChoice] = Detect.configFolders(), among accounts: [AccountEntry] = []) -> [FoundFolder] {
        folders.compactMap { f in
            guard Account.isDefault(configDir: f.path),
                  Account.signedInSeat(configDir: f.path) != nil, let email = Account.expectedEmail(configDir: f.path),
                  !accounts.contains(where: { !isImplicitMain($0, signedInCounts: false) && FolderKey.canonical($0.configDir) == FolderKey.canonical(f.path) }) else { return nil }
            let facts = AccountFacts.of(configDir: f.path)
            let detail = [facts?.plan.map(Account.planWords), facts?.org].compactMap { $0 }.joined(separator: " · ")
            return FoundFolder(path: f.path, email: email, detail: detail)
        }
    }

    /// A team's name (the organisation), else the address's name part (only while addresses are shown: a hidden address gives no
    /// part of itself, not as a name either); names can't hold / or :. An organisation name that holds an address or an id
    /// (AccountFacts.orgWords: "Personal") is never proposed. `blur`: a test override of the setting.
    @preconcurrency @MainActor static func suggestedName(folder: String, blur: Bool? = nil) -> String {
        let facts = AccountFacts.of(configDir: folder)
        var name = facts?.org.flatMap { $0 == "Personal" || AddressSettings.hides($0) ? nil : $0 } ?? ""
        if name.isEmpty, !(blur ?? AddressPrivacy.shared.blur), let email = facts?.seat.email ?? Account.expectedEmail(configDir: folder) {
            name = String(email.split(separator: "@").first ?? "")
        }
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? "Claude" : name
    }

    /// The folder Sign in… signs in to: always ~/.claude (Claude Code's own login there, with CLAUDE_CONFIG_DIR unset: the
    /// default profile, which the usual Claude app shares). It is offered only while ~/.claude has no sign-in; one that is
    /// signed in is used as it is (a signed-in ~/.claude is offered first, Use).
    static let signInFolder = "~/.claude"

    /// ~/.claude is signed in: the first profile uses it as it is; the page says so in one line.
    static func defaultSignedIn() -> Bool { Account.signedInSeat(configDir: signInFolder) != nil }

    /// The one line on step 2 when ~/.claude is already signed in.
    static let usesDefaultLine = "The first profile uses ~/.claude as it is, with the usual Claude app. Other accounts come later, by themselves or with New profile."
    /// The one line under Sign in…, when ~/.claude has no sign-in yet.
    static let signsIntoDefaultLine = "Sign in… signs Claude Code into ~/.claude, the folder the usual Claude app uses too. Other accounts come later, by themselves or with New profile."

    /// Why the optional address can't be used, or nil (empty is fine).
    static func addressProblem(_ email: String) -> String? {
        let e = email.trimmingCharacters(in: .whitespaces)
        if e.isEmpty { return nil }
        return e.contains("@") && !e.hasPrefix("@") && !e.hasSuffix("@") && !e.contains(" ") ? nil : "That doesn't look like an email address; leave it empty to type it in the browser."
    }
}

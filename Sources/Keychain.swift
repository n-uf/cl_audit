// The Keychain item (cl_audit's; it came from cl_kit's ClaudeAuth): the folder's sign-in, read with Apple's `security` tool
// the way Claude Code reads it.
// Claude Code stores the item through that tool, so the item already trusts it: no prompt, and no new Keychain
// permission for the app (reading it through the Keychain API needs "Always Allow", which is lost every time Claude Code
// saves a renewed sign-in). Read only: never written, copied, moved or deleted here (sign-out is Claude Code's own
// `claude auth logout`). The text read stays in memory: only the sign-in's named fields come out (DirectSignIn.parse, below), the
// token inside a DirectCredential (cl_kit's AgentUsageDirect: it has no text, no JSON and no equality), and nothing of it is printed or
// logged.
//
// The one file that touches the Keychain, and the app's one CredentialSource: ClaudeAuth reaches the store through the same reader, without
// the token (StoredCredential; `AuthTools.systemWithKeychain`); the kit itself holds no Keychain code.

import AgentUsageDirect
import ClaudeAuth
import Foundation
import os
import ProfileCore
import Runs

// The item's text, parsed. Never logs or keeps the text.
extension DirectSignIn {
    /// What `security -w` printed for an item that was read: the sign-in; `.notFound` when the item is there but holds no
    /// sign-in any more (signed out, `emptied`); else `.unreadable` (a token that couldn't go in a request among them).
    static func parse(_ out: Data) -> DirectSignIn {
        guard let json = decode(out).flatMap(JSONValue.parse)?.object else { return .unreadable }
        guard let oauth = json["claudeAiOauth"]?.object, let token = oauth["accessToken"]?.string, !token.isEmpty
        else { return emptied(json) ? .notFound : .unreadable }
        let expires = oauth["expiresAt"]?.double.map { Date(timeIntervalSince1970: $0 / 1000) }
        return DirectCredential(token, expiresAt: expires, plan: oauth["subscriptionType"]?.string).map(DirectSignIn.signedIn) ?? .unreadable
    }

    /// What Claude Code keeps in the item beside the sign-in (its connectors' and plugins' own), which stays when it signs out.
    private static let besideSignIn: Set<String> = ["mcpOAuth", "mcpOAuthClientConfig", "pluginSecrets", "trustedDeviceToken", "organizationUuid"]

    /// What a sign-in says beside its access token.
    private static let signInFacts: Set<String> = ["refreshToken", "expiresAt", "refreshTokenExpiresAt", "scopes", "subscriptionType", "rateLimitTier"]

    /// An item Claude Code emptied (it does when Anthropic refuses to renew the sign-in): signed out, until someone signs in
    /// again. Either the access token is there by name and blank, with no refresh token; or no access token is named at all, and
    /// then only when every name in the item is one listed above: an unknown one could be a sign-in in a new form, never called
    /// signed out. (The lists are by hand: a name Claude Code adds later makes such an item "can't be read yet" again.)
    private static func emptied(_ json: [String: JSONValue]) -> Bool {
        func blank(_ v: JSONValue?) -> Bool { v == nil || v == .null || v?.string?.isEmpty == true }
        let held = json["claudeAiOauth"]
        guard let oauth = held == nil || held == .null ? [:] : held?.object,
              blank(oauth["accessToken"]), blank(oauth["refreshToken"]) else { return false }
        if oauth["accessToken"] != nil { return true }
        return Set(oauth.keys).isSubset(of: signInFacts) && Set(json.keys).isSubset(of: besideSignIn.union(["claudeAiOauth"]))
    }

    /// `security -w` prints the stored text, or hex when it isn't plain text.
    static func decode(_ raw: Data) -> Data? {
        guard let text = String(data: raw, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        if text.hasPrefix("{") { return Data(text.utf8) }
        guard text.count % 2 == 0, text.allSatisfy(\.isHexDigit) else { return nil }
        var bytes = [UInt8]()
        var i = text.startIndex
        while i < text.endIndex {
            let j = text.index(i, offsetBy: 2)
            guard let b = UInt8(text[i..<j], radix: 16) else { return nil }
            bytes.append(b)
            i = j
        }
        return Data(bytes)
    }
}

/// The Keychain as the app's store of sign-ins: `security` run by `tool` (the checks pass a fake). `@unchecked`: the tool is given
/// once, and the real one starts a program of its own each time.
struct KeychainSignInReader: CredentialSource, @unchecked Sendable {
    let tool: KeychainSignIn.Tool
    let user: String
    init(user: String = NSUserName(), tool: @escaping KeychainSignIn.Tool = KeychainSignIn.system) { self.user = user; self.tool = tool }
    func credential(for folder: AuthFolder) -> DirectSignIn { KeychainSignIn.read(folder, user: user, tool: tool) }
}

extension AuthTools {
    /// The real Mac's tools with the Keychain reader (cl_audit's).
    static var systemWithKeychain: AuthTools {
        var t = AuthTools.system
        t.stored = StoredCredential(KeychainSignInReader())
        return t
    }
}

enum KeychainSignIn {
    /// What runs `security`: arguments in, exit status and output out. The checks pass a fake (no real Keychain).
    typealias Tool = ([String]) -> (status: Int32, output: Data)

    /// `security`'s exit status for "no such item".
    static let notFoundStatus: Int32 = 44

    /// The folder's sign-in: a credential (with its expiry and plan), no item at all or only emptied ones (`.notFound`), an item
    /// refused or that timed out (`.denied`), or an item whose text isn't a sign-in in a known form (`.unreadable`). Each item name the
    /// folder may have (AuthFolder.keychainItems), first under the user's own account name, then under any.
    static func read(_ folder: AuthFolder, user: String = NSUserName(), tool: Tool = system) -> DirectSignIn {
        for service in folder.keychainItems {
            for account in [user as String?, nil] {
                var args = ["find-generic-password", "-s", service, "-w"]
                if let account { args += ["-a", account] }
                let (status, out) = tool(args)
                if status == notFoundStatus { continue }
                if status != 0 { return .denied }
                let found = DirectSignIn.parse(out)
                if case .notFound = found { continue }      // an emptied one: the sign-in may be under the next name
                return found
            }
        }
        return .notFound
    }

    /// Reads a profile's sign-in, the same way Claude Code reads it: a credential; no item at all, or one Claude Code emptied
    /// (`.notFound`: signed out); an item that was refused or timed out (`.denied`); an item whose text isn't the expected shape
    /// (`.unreadable`). Each with its own words (FetchState.menuText).
    static func read(_ account: Account) -> DirectSignIn { read(account.authFolder, tool: runSecurity) }

    /// The check's seam: what runs `security` for a profile (arguments in, exit status and output out).
    static var runSecurity: Tool {
        get { securityHeld.withLockUnchecked { $0 } }
        set {
            let old = securityHeld.withLockUnchecked { held -> Tool in
                let was = held; held = newValue; return was
            }
            withExtendedLifetime(old) {}        // (let go of once the lock is free)
        }
    }
    private static let securityHeld = OSAllocatedUnfairLock<Tool>(uncheckedState: system)

    /// The real tool: /usr/bin/security, its output kept in memory only; a locked Keychain can keep it waiting, so after
    /// `timeout` seconds it is stopped and the read counts as refused.
    static func system(_ args: [String]) -> (status: Int32, output: Data) { run(args, timeout: 30) }

    /// `executable`: the checks run a stand-in (the timeout with /bin/sleep); the app, `security` only.
    /// Through Runs' Runner (its output read while it runs, kept in memory only): stopped by the timeout, ended by a signal,
    /// or a text not read whole (never a cut-short sign-in taken for one), it is refused (-1) whatever it printed.
    static func run(_ args: [String], timeout: TimeInterval, executable: String = "/usr/bin/security") -> (status: Int32, output: Data) {
        guard let r = Runner.run(Program(executable, args, timeout: timeout, grace: 5, keepOutput: true, outputCap: 4 << 20, drain: 10)),
              !r.signaled, r.complete else { return (-1, Data()) }
        return (r.status, r.output)
    }
}
